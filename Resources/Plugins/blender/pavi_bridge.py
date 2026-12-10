"""Pavi Bridge – lässt den Sprachassistenten Pavi Python-Code in Blender ausführen.

Installieren: Blender → Einstellungen → Add-ons → ⌄ → „Von Datei installieren …“ → diese Datei wählen
und das Häkchen bei „Pavi Bridge“ setzen.

Die Brücke hört nur auf 127.0.0.1:9876 (nicht im Netzwerk erreichbar). Protokoll: eine JSON-Zeile
{"code": "..."} hin, eine JSON-Zeile {"ok": true, "output": "..."} bzw. {"ok": false, "error": "..."} zurück.
Der Code läuft im Hauptthread von Blender (über einen Timer), dort ist bpy sicher nutzbar.
"""

bl_info = {
    "name": "Pavi Bridge",
    "author": "Pavi",
    "version": (1, 0, 0),
    "blender": (3, 2, 0),
    "location": "Hintergrund (127.0.0.1:9876)",
    "description": "Sprachsteuerung mit Pavi: führt Python-Befehle von Pavi in Blender aus (nur lokal).",
    "category": "System",
}

import contextlib
import io
import json
import queue
import socket
import threading
import traceback

import bpy

HOST, PORT = "127.0.0.1", 9876

_jobs: "queue.Queue" = queue.Queue()
_server = None
_namespace: dict = {}


# --- Helfer, die im Code von Pavi/Claude zur Verfügung stehen ---------------------------------

def view3d():
    """Kontext des ersten 3D-Viewports – für Operatoren, die einen brauchen:
    `with view3d(): bpy.ops.view3d.view_axis(type='FRONT')`"""
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == "VIEW_3D":
                region = next(r for r in area.regions if r.type == "WINDOW")
                return bpy.context.temp_override(window=window, area=area, region=region)
    raise RuntimeError("Kein 3D-Viewport offen")


def shading(kind):
    """Darstellung aller 3D-Viewports: 'WIREFRAME', 'SOLID', 'MATERIAL' oder 'RENDERED'."""
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == "VIEW_3D":
                area.spaces.active.shading.type = kind


def set_engine(name):
    """Renderer wählen: 'CYCLES', 'EEVEE' oder 'WORKBENCH' (passt sich der Blender-Version an)."""
    available = {i.identifier for i in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items}
    wanted = {"EEVEE": ["BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"], "WORKBENCH": ["BLENDER_WORKBENCH"]}.get(name, [name])
    for engine in wanted:
        if engine in available:
            bpy.context.scene.render.engine = engine
            return engine
    raise ValueError(f"Renderer {name} nicht verfügbar")


# --- Ausführen im Hauptthread --------------------------------------------------------------------

def _run(code):
    ns = _namespace
    ns.update({"bpy": bpy, "C": bpy.context, "D": bpy.data,
               "view3d": view3d, "shading": shading, "set_engine": set_engine})
    ns.pop("result", None)
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        exec(compile(code, "<pavi>", "exec"), ns)
    text = out.getvalue()
    result = ns.get("result")
    if result is not None:
        text += result if isinstance(result, str) else repr(result)
    return text


def _pump():
    while True:
        try:
            code, reply = _jobs.get_nowait()
        except queue.Empty:
            break
        try:
            reply({"ok": True, "output": _run(code)})
        except Exception:
            reply({"ok": False, "error": traceback.format_exc(limit=4)})
    return 0.05


# --- Netzwerk (Hintergrund-Thread) --------------------------------------------------------------

def _handle(conn):
    with conn:
        conn.settimeout(10)
        buf = b""
        try:
            while b"\n" not in buf:
                chunk = conn.recv(65536)
                if not chunk:
                    break
                buf += chunk
            code = json.loads(buf.split(b"\n", 1)[0].decode("utf-8"))["code"]
        except Exception:
            conn.sendall(b'{"ok": false, "error": "Ungueltige Anfrage"}\n')
            return
        done = threading.Event()
        box = {}

        def reply(obj):
            box["r"] = obj
            done.set()

        _jobs.put((code, reply))
        if not done.wait(120):
            box["r"] = {"ok": False, "error": "Blender ist beschäftigt (Zeitüberschreitung)."}
        conn.settimeout(None)
        conn.sendall((json.dumps(box["r"], ensure_ascii=False) + "\n").encode("utf-8"))


def _serve(sock):
    while True:
        try:
            conn, _ = sock.accept()
        except OSError:
            break
        threading.Thread(target=_handle, args=(conn,), daemon=True).start()


def register():
    global _server
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind((HOST, PORT))
    except OSError as e:
        sock.close()
        print(f"Pavi Bridge: Port {PORT} belegt ({e}) – läuft Blender schon ein zweites Mal?")
        return
    sock.listen(4)
    _server = sock
    threading.Thread(target=_serve, args=(sock,), daemon=True).start()
    if not bpy.app.timers.is_registered(_pump):
        bpy.app.timers.register(_pump, persistent=True)
    print(f"Pavi Bridge: hört auf {HOST}:{PORT}")


def unregister():
    global _server
    if bpy.app.timers.is_registered(_pump):
        bpy.app.timers.unregister(_pump)
    if _server is not None:
        with contextlib.suppress(OSError):
            _server.shutdown(socket.SHUT_RDWR)
        with contextlib.suppress(OSError):
            _server.close()
        _server = None
