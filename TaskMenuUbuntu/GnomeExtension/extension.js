// What TaskMenu needs from GNOME and an app cannot do itself on Wayland: the
// icon in the top bar with the task panel under it, a window that stays on top,
// and a shortcut that works in every app.
//
// The panel is a window of TaskMenu itself, and the app decides everything
// (TaskMenuUbuntu/App/GnomeAddOn.swift): no tasks, no settings and no network
// are in here. Whenever this is missing or fails, TaskMenu shows its usual icon
// instead.

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

const NAME = 'dev.nijaba.TaskMenu.Panel';
const PATH = '/dev/nijaba/TaskMenu/Panel';
// Windows are named as GTK names them. The signals go only to the app that
// called; a token is GNOME's leave for the app to come to the front.
//
// Attach: show the icon, with a text beside it, for this panel window.
// SetMenu: the menu of a right click, as ids and titles; no title for a line.
// KeepOnTop: also on every workspace, but not over another app's window that
//   fills the screen.
// GrabShortcut: as GTK writes it, in place of the last one; empty for none.
//   False when it is taken.
// Clicked: the icon. Dismissed: a click on GNOME itself, outside the panel.
const INTERFACE = `
<node><interface name="${NAME}">
  <method name="Attach"><arg name="window" type="o" direction="in"/><arg name="label" type="s" direction="in"/></method>
  <method name="Detach"/>
  <method name="SetMenu"><arg name="items" type="a(ss)" direction="in"/></method>
  <method name="KeepOnTop"><arg name="window" type="o" direction="in"/><arg name="on" type="b" direction="in"/></method>
  <method name="GrabShortcut">
    <arg name="accelerator" type="s" direction="in"/><arg name="succeeded" type="b" direction="out"/>
  </method>
  <signal name="Clicked"/>
  <signal name="Dismissed"/>
  <signal name="Chosen"><arg name="id" type="s"/><arg name="token" type="s"/></signal>
  <signal name="ShortcutPressed"><arg name="token" type="s"/></signal>
</interface></node>`;

const GAP = 4;
// How much of the screen a window covers for the one on top to give way.
const FILLS = 0.9;

export default class TaskMenuPanelExtension extends Extension {
    enable() {
        this._app = null;
        this._menuItems = [];
        this._windowSignals = new Map();
        this._service = Gio.DBusExportedObject.wrapJSObject(INTERFACE, this);
        this._service.export(Gio.DBus.session, PATH);
        global.display.connectObject(
            'window-created', (_display, window) => this._watch(window),
            'notify::focus-window', () => this._focusChanged(),
            'accelerator-activated', (_display, action, _device, time) => this._shortcutPressed(action, time), this);
        // Last, so that the app only hears of an add-on that works.
        this._nameId = Gio.DBus.session.own_name(NAME, Gio.BusNameOwnerFlags.NONE, null, null);
    }

    disable() {
        Gio.DBus.session.unown_name(this._nameId);
        global.display.disconnectObject(this);
        this._focus?.disconnectObject(this);
        this._focus = null;
        for (const [window, id] of this._windowSignals)
            window.disconnect(id);
        this._windowSignals = null;
        this._drop();
        this._service.unexport();
        this._service = null;
    }

    // MARK: - From the app

    AttachAsync([window, label], invocation) {
        this._answer(invocation, () => {
            this._app.panel = window;
            if (!this._button)
                this._addButton();
            this._label.text = label;
            this._label.visible = label !== '';
        }, () => this._removeButton());
    }

    DetachAsync(_parameters, invocation) {
        if (this._app?.name === invocation.get_sender())
            this._removeButton();
        invocation.return_value(null);
    }

    SetMenuAsync([items], invocation) {
        this._answer(invocation, () => {
            this._menuItems = items;
            this._fillMenu();
        });
    }

    KeepOnTopAsync([path, on], invocation) {
        this._answer(invocation, () => {
            if (this._kept && !(on && this._kept.path === path))
                this._release();
            if (on && !this._kept) {
                this._kept = {path, window: null, isBehind: false};
                for (const actor of global.get_window_actors())
                    this._keep(actor.meta_window);
            }
        });
    }

    GrabShortcutAsync([accelerator], invocation) {
        this._answer(invocation, () => {
            // The last one stays when the new one is taken.
            if (accelerator && accelerator === this._shortcut?.accelerator)
                return true;
            const action = accelerator
                ? global.display.grab_accelerator(accelerator, Meta.KeyBindingFlags.IGNORE_AUTOREPEAT)
                : Meta.KeyBindingAction.NONE;
            if (accelerator && action === Meta.KeyBindingAction.NONE)
                return false;
            this._ungrab();
            if (accelerator) {
                this._shortcut = {accelerator, action};
                Main.wm.allowKeybinding(
                    Meta.external_binding_name_for_action(action), Shell.ActionMode.NORMAL | Shell.ActionMode.OVERVIEW);
            }
            return true;
        });
    }

    // Runs a call of the app, which becomes the one this works for.
    _answer(invocation, action, failed = () => {}) {
        try {
            const sender = invocation.get_sender();
            if (this._app?.name !== sender) {
                this._drop();
                const watch = Gio.bus_watch_name(
                    Gio.BusType.SESSION, sender, Gio.BusNameWatcherFlags.NONE, null, () => this._drop());
                this._app = {name: sender, watch, panel: null};
            }
            const result = action();
            invocation.return_value(result === undefined ? null : new GLib.Variant('(b)', [result]));
        } catch (error) {
            failed();
            invocation.return_dbus_error(`${NAME}.Failed`, `${error}`);
            logError(error, 'TaskMenu Panel');
        }
    }

    _drop() {
        if (this._app)
            Gio.bus_unwatch_name(this._app.watch);
        this._removeButton();
        this._release();
        this._ungrab();
        this._menuItems = [];
        this._app = null;
    }

    _tell(signal, ...texts) {
        if (this._app) {
            Gio.DBus.session.emit_signal(
                this._app.name, PATH, NAME, signal, new GLib.Variant(`(${'s'.repeat(texts.length)})`, texts));
        }
    }

    _token(time) {
        const info = Gio.AppInfo.create_from_commandline(
            'taskmenu', 'TaskMenu', Gio.AppInfoCreateFlags.SUPPORTS_STARTUP_NOTIFICATION);
        return global.create_app_launch_context(time, -1).get_startup_notify_id(info, []) ?? '';
    }

    // MARK: - The icon

    _addButton() {
        this._button = new PanelMenu.Button(0.5, 'TaskMenu', true);
        this._button.add_style_class_name('taskmenu-panel-button');
        const content = new St.BoxLayout({style_class: 'taskmenu-panel-content'});
        content.add_child(new St.Icon({
            gicon: Gio.icon_new_for_string(`${this.path}/taskmenu-symbolic.svg`),
            style_class: 'system-status-icon',
        }));
        this._label = new St.Label({y_align: Clutter.ActorAlign.CENTER});
        content.add_child(this._label);
        const click = new St.Button({
            child: content, accessible_name: 'TaskMenu', button_mask: St.ButtonMask.ONE | St.ButtonMask.THREE,
        });
        click.connect('clicked', (_click, button) => {
            const [, , modifiers] = global.get_pointer();
            if (button === Clutter.BUTTON_SECONDARY || modifiers & Clutter.ModifierType.CONTROL_MASK)
                this._openMenu();
            else
                this._clicked();
        });
        this._button.add_child(click);

        // Not the button's own menu, which every click would open.
        this._menu = new PopupMenu.PopupMenu(this._button, 0.5, St.Side.TOP);
        this._menu.actor.add_style_class_name('panel-menu');
        Main.uiGroup.add_child(this._menu.actor);
        this._menu.actor.hide();
        this._menus = new PopupMenu.PopupMenuManager(this._button);
        this._menus.addMenu(this._menu);
        this._fillMenu();

        Main.panel.addToStatusArea(this.uuid, this._button);
    }

    _removeButton() {
        this._closed();
        this._menu?.destroy();
        this._menu = null;
        this._menus = null;
        this._button?.destroy();
        this._button = null;
        this._label = null;
    }

    _clicked() {
        Main.overview.hide();
        this._tell('Clicked');
    }

    _fillMenu() {
        this._menu?.removeAll();
        for (const [id, title] of this._menuItems) {
            if (title)
                this._menu?.addAction(title, event => this._tell('Chosen', id, this._token(event.get_time())));
            else
                this._menu?.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        }
    }

    _openMenu() {
        if (this._panel)
            this._tell('Dismissed');
        if (!this._menu.isEmpty())
            this._menu.toggle();
    }

    // MARK: - Windows

    _isApps(window, path) {
        return window.get_gtk_unique_bus_name() === this._app?.name && window.get_gtk_window_object_path() === path;
    }

    _watch(window) {
        // The app's name for a window is known once it is shown.
        const id = window.connect('shown', () => {
            window.disconnect(id);
            this._windowSignals.delete(window);
            if (this._button && this._isApps(window, this._app.panel)) {
                this._opened(window);
                this._place(window);
            } else {
                this._keep(window);
            }
        });
        this._windowSignals.set(window, id);
        window.connect('unmanaged', () => this._windowSignals?.delete(window));
    }

    // MARK: - The panel window

    _place(window) {
        const [x, y] = this._button.get_transformed_position();
        const [width, height] = this._button.get_transformed_size();
        const area = Main.layoutManager.getWorkAreaForMonitor(Main.layoutManager.primaryIndex);
        const frame = window.get_frame_rect();
        const panelWidth = Math.min(frame.width, area.width - 2 * GAP);
        const panelHeight = Math.min(frame.height, area.height - 2 * GAP);
        const left = Math.round(x + (width - panelWidth) / 2);
        window.move_resize_frame(
            true,
            Math.max(area.x + GAP, Math.min(left, area.x + area.width - panelWidth - GAP)),
            Math.max(area.y, Math.round(y + height)) + GAP,
            panelWidth, panelHeight);
        window.make_above();
        window.hide_from_window_list?.(); // since GNOME 49
        window.activate(global.get_current_time());
    }

    // Until the panel closes: the app sees by the focus when another window is
    // clicked, but not a click on the dock, the top bar or the empty desktop.
    _opened(window) {
        this._closed();
        this._panel = window;
        window.connectObject('unmanaged', () => this._closed(), this);
        global.stage.connectObject('captured-event', (_stage, event) => {
            const type = event.type();
            if ((type === Clutter.EventType.BUTTON_PRESS || type === Clutter.EventType.TOUCH_BEGIN) &&
                this._isOutside(global.stage.get_event_actor(event)))
                this._tell('Dismissed');
            return Clutter.EVENT_PROPAGATE;
        }, this);
    }

    _closed() {
        this._panel?.disconnectObject(this);
        this._panel = null;
        global.stage.disconnectObject(this);
    }

    _isOutside(actor) {
        if (!actor || this._button?.contains(actor) || Main.layoutManager.keyboardBox.contains(actor))
            return false;
        for (let next = actor; next; next = next.get_parent()) {
            if (next instanceof Meta.WindowActor)
                return next.meta_window.get_pid() !== this._panel.get_pid();
        }
        return true;
    }

    // MARK: - The window on top

    _keep(window) {
        if (!this._kept || this._kept.window || !this._isApps(window, this._kept.path))
            return;
        this._kept.window = window;
        this._kept.isBehind = false;
        window.connectObject('unmanaged', () => {
            if (this._kept?.window === window)
                this._kept.window = null;
        }, this);
        window.stick();
        window.make_above();
        this._focusChanged();
    }

    _release() {
        const window = this._kept?.window;
        this._kept = null;
        if (!window)
            return;
        window.disconnectObject(this);
        window.unstick();
        window.unmake_above();
    }

    _focusChanged() {
        this._focus?.disconnectObject(this);
        this._focus = null;
        const focus = global.display.focus_window;
        const window = this._kept?.window;
        if (!window || !focus)
            return;
        if (focus.get_pid() !== window.get_pid()) {
            this._focus = focus;
            focus.connectObject(
                'size-changed', () => this._step(),
                'unmanaged', () => (this._focus = null), this);
        }
        this._step();
    }

    // Behind the window in use while that fills the screen, else on top.
    _step() {
        const window = this._kept?.window;
        if (!window)
            return;
        const isBehind = this._focus !== null && this._fillsScreen(this._focus, window.get_monitor());
        if (isBehind === this._kept.isBehind)
            return;
        this._kept.isBehind = isBehind;
        if (isBehind) {
            window.unmake_above();
            this._focus.raise(); // unmake_above puts the window in front
        } else {
            window.make_above();
        }
    }

    _fillsScreen(window, monitor) {
        if (window.get_monitor() !== monitor || window.get_window_type() === Meta.WindowType.DESKTOP)
            return false;
        const area = Main.layoutManager.getWorkAreaForMonitor(monitor);
        const frame = window.get_frame_rect();
        return window.is_fullscreen() || frame.width * frame.height >= FILLS * area.width * area.height;
    }

    // MARK: - The shortcut

    _ungrab() {
        if (!this._shortcut)
            return;
        Main.wm.allowKeybinding(
            Meta.external_binding_name_for_action(this._shortcut.action), Shell.ActionMode.NONE);
        global.display.ungrab_accelerator(this._shortcut.action);
        this._shortcut = null;
    }

    _shortcutPressed(action, time) {
        if (!this._shortcut || action !== this._shortcut.action)
            return;
        Main.overview.hide();
        this._tell('ShortcutPressed', this._token(time));
    }
}
