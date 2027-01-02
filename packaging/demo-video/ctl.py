import os,sys,time,json
from gi.repository import Gio,GLib
os.environ['DBUS_SESSION_BUS_ADDRESS']=open(os.environ['DESK']+'/bus').read().strip()
bus=Gio.bus_get_sync(Gio.BusType.SESSION)
def call(n,p,i,m,a=None,r=None):
    return bus.call_sync(n,p,i,m,a,r,0,60000,None).unpack()
def js(c):
    ok,o=call('org.gnome.Shell','/org/gnome/Shell','org.gnome.Shell','Eval',GLib.Variant('(s)',(c,)))
    if not ok:print('JS',o[:300])
    return o
def init():
    js("""const Clutter=imports.gi.Clutter;const s=Clutter.get_default_backend().get_default_seat();
    global._p=s.create_virtual_device(Clutter.InputDeviceType.POINTER_DEVICE);global._k=s.create_virtual_device(Clutter.InputDeviceType.KEYBOARD_DEVICE);1""")
P=[600,400]
def at(x,y):js(f"global._p.notify_absolute_motion(imports.gi.GLib.get_monotonic_time(),{x},{y});1")
def move(x,y,t=.6):
    x0,y0=P;n=max(2,int(t*40));t0=time.time()
    for i in range(1,n+1):
        k=i/n;e=k*k*(3-2*k);at(x0+(x-x0)*e,y0+(y-y0)*e)
        d=t0+t*i/n-time.time()
        if d>0:time.sleep(d)
    P[:]=[x,y]
def btn(down,b=1):js(f"global._p.notify_button(imports.gi.GLib.get_monotonic_time(),{b},{1 if down else 0});1")
def click(x=None,y=None,t=.6,b=1):
    if x is not None:move(x,y,t);time.sleep(.12)
    btn(1,b);time.sleep(.07);btn(0,b)
def drag(x0,y0,x,y,t=1.2):
    move(x0,y0);time.sleep(.2);btn(1);time.sleep(.15);move(x,y,t);time.sleep(.15);btn(0)
def key(v):js(f"global._k.notify_keyval(imports.gi.GLib.get_monotonic_time(),{v},1);global._k.notify_keyval(imports.gi.GLib.get_monotonic_time(),{v},0);1")
def typ(s,d=.055):
    for c in s:key(ord(c));time.sleep(d)
def shot(f):call('org.gnome.Shell.Screenshot','/org/gnome/Shell/Screenshot','org.gnome.Shell.Screenshot','Screenshot',GLib.Variant('(bbs)',(True,False,f)))
def rec(f):
    print(call('org.gnome.Shell.Screencast','/org/gnome/Shell/Screencast','org.gnome.Shell.Screencast','Screencast',GLib.Variant('(sa{sv})',(f,{'framerate':GLib.Variant('i',30),'draw-cursor':GLib.Variant('b',True)}))))
def stop():call('org.gnome.Shell.Screencast','/org/gnome/Shell/Screencast','org.gnome.Shell.Screencast','StopScreencast')
def wins():
    return json.loads(json.loads(js("JSON.stringify(global.get_window_actors().map(a=>{const w=a.meta_window,r=w.get_frame_rect();return [w.get_title(),r.x,r.y,r.width,r.height,w.get_pid()]}))")))
def place(pid,x,y,w=None,h=None):
    js(f"for(const a of global.get_window_actors()){{const m=a.meta_window;if(m.get_pid()=={pid}){{"+(f"m.move_resize_frame(true,{x},{y},{w},{h})" if w else f"m.move_frame(true,{x},{y})")+"}}1")
def start():
    init();print(js("Main.overview.hide();Main.overview.visible"))
    for i in range(20):
        time.sleep(.3)
        if js("Main.overview.visible")=='false':break
    time.sleep(.6)
def scroll(n,down=True,d=.12):
    for i in range(n):
        js(f"global._p.notify_discrete_scroll(imports.gi.GLib.get_monotonic_time(),imports.gi.Clutter.ScrollDirection.{'DOWN' if down else 'UP'},imports.gi.Clutter.ScrollSource.WHEEL);1");time.sleep(d)
def cap(t=None):
    """Caption across the bottom of the screen; cap() removes it."""
    js("if(global._cap){global._cap.destroy();global._cap=null}1")
    if t:js("""const St=imports.gi.St,C=imports.gi.Clutter;const m=Main.layoutManager.primaryMonitor;
    const l=new St.Label({text:%s,style:'background-color:rgba(20,20,20,0.92);color:#fff;font-size:22px;padding:12px 24px;border-radius:12px;text-align:center;'});
    l.clutter_text.line_wrap=true;l.set_width(Math.min(1200,m.width-200));Main.layoutManager.uiGroup.add_child(l);global._cap=l;
    const[,h]=l.get_preferred_height(l.width);l.set_position(Math.round(m.x+(m.width-l.width)/2),Math.round(m.y+m.height-h-24));1"""%json.dumps(t))
def front(title):
    """Brings the window whose title contains the text to the front."""
    js("const w=global.get_window_actors().map(a=>a.meta_window).find(w=>(w.get_title()||'').includes(%s));if(w)w.activate(global.get_current_time());!!w"%json.dumps(title));time.sleep(.5)
