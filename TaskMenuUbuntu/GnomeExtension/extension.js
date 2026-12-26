// The icon in GNOME's top bar that TaskMenu's task panel opens under.
//
// The panel is a window of TaskMenu itself (TaskMenuUbuntu/App/TaskPanel.swift).
// An app cannot choose where its window goes on Wayland, so this does that, and
// nothing else: no tasks, no settings and no network are in here. Whenever this
// is missing or fails, TaskMenu shows its usual icon instead.

import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';

const NAME = 'dev.nijaba.TaskMenu.Panel';
const PATH = '/dev/nijaba/TaskMenu/Panel';
// Attach: the app's panel window, as GTK names it, and the text beside the icon.
// Clicked: only to the attached app.
const INTERFACE = `
<node><interface name="${NAME}">
  <method name="Attach"><arg name="window" type="o" direction="in"/><arg name="label" type="s" direction="in"/></method>
  <method name="Detach"/>
  <signal name="Clicked"/>
</interface></node>`;

const GAP = 4;

export default class TaskMenuPanelExtension extends Extension {
    enable() {
        this._app = null;
        this._windowSignals = new Map();
        this._service = Gio.DBusExportedObject.wrapJSObject(INTERFACE, this);
        this._service.export(Gio.DBus.session, PATH);
        this._createdId = global.display.connect('window-created', (_display, window) => this._watch(window));
        // Last, so that the app only hears of an add-on that works.
        this._nameId = Gio.DBus.session.own_name(NAME, Gio.BusNameOwnerFlags.NONE, null, null);
    }

    disable() {
        Gio.DBus.session.unown_name(this._nameId);
        global.display.disconnect(this._createdId);
        for (const [window, id] of this._windowSignals)
            window.disconnect(id);
        this._windowSignals = null;
        this._detach();
        this._service.unexport();
        this._service = null;
    }

    // MARK: - From the app

    AttachAsync([window, label], invocation) {
        try {
            const sender = invocation.get_sender();
            if (this._app?.name !== sender) {
                this._detach();
                const watch = Gio.bus_watch_name(
                    Gio.BusType.SESSION, sender, Gio.BusNameWatcherFlags.NONE, null, () => this._detach());
                this._app = {name: sender, watch};
                this._addButton();
            }
            this._app.window = window;
            this._label.text = label;
            this._label.visible = label !== '';
            invocation.return_value(null);
        } catch (error) {
            this._detach();
            invocation.return_dbus_error(`${NAME}.Failed`, `${error}`);
            logError(error, 'TaskMenu Panel');
        }
    }

    DetachAsync(_parameters, invocation) {
        if (this._app?.name === invocation.get_sender())
            this._detach();
        invocation.return_value(null);
    }

    _detach() {
        if (this._app)
            Gio.bus_unwatch_name(this._app.watch);
        this._app = null;
        this._button?.destroy();
        this._button = null;
        this._label = null;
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
        const click = new St.Button({child: content, accessible_name: 'TaskMenu'});
        click.connect('clicked', () => this._clicked());
        this._button.add_child(click);
        Main.panel.addToStatusArea(this.uuid, this._button);
    }

    _clicked() {
        Main.overview.hide();
        Gio.DBus.session.emit_signal(this._app.name, PATH, NAME, 'Clicked', null);
    }

    // MARK: - The panel window

    _watch(window) {
        // The app's name for a window is known once it is shown.
        const id = window.connect('shown', () => {
            window.disconnect(id);
            this._windowSignals.delete(window);
            if (this._app && window.get_gtk_unique_bus_name() === this._app.name &&
                window.get_gtk_window_object_path() === this._app.window)
                this._place(window);
        });
        this._windowSignals.set(window, id);
        window.connect('unmanaged', () => this._windowSignals?.delete(window));
    }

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
}
