import lldb, time

LOG = open('/tmp/ma/usbtrace2.log', 'a')
pending = {}

def log(s):
    LOG.write('%s %s\n' % (time.strftime('%H:%M:%S') + ('.%03d' % (int(time.time() * 1000) % 1000)), s)); LOG.flush()

def reg(frame, name):
    return frame.FindRegister(name).GetValueAsUnsigned()

def mem(proc, addr, n):
    if not addr or n <= 0 or n > 2048: return ''
    err = lldb.SBError()
    d = proc.ReadMemory(addr, n, err)
    return d.hex() if err.Success() and d else '<unreadable>'

def ret_bp(frame, bp_loc, d):
    t = frame.GetThread().GetThreadID()
    info = pending.pop(t, None)
    if info:
        proc = frame.GetThread().GetProcess()
        label, addr, n = info
        log('      <- %s data=%s rc(x0)=0x%x' % (label, mem(proc, addr, n), reg(frame, 'x0') & 0xFFFFFFFF))
    return False

def arm_return(frame, label, addr, n):
    lr = reg(frame, 'lr')
    pending[frame.GetThread().GetThreadID()] = (label, addr, n)
    bp = frame.GetThread().GetProcess().GetTarget().BreakpointCreateByAddress(lr)
    bp.SetOneShot(True)
    bp.SetScriptCallbackFunction('usbtrace2.ret_bp')

# MacUVCCameraControlImp::SendControllerRequeset(IOUSBDevRequest): x0 this, x1 -> struct (copied by the caller)
def request(frame, bp_loc, d):
    proc = frame.GetThread().GetProcess()
    p = reg(frame, 'x1')
    raw = proc.ReadMemory(p, 24, lldb.SBError())
    if not raw:
        log('REQ <unreadable struct at 0x%x>' % p); return False
    bm, br = raw[0], raw[1]
    wValue = raw[2] | raw[3] << 8; wIndex = raw[4] | raw[5] << 8; wLength = raw[6] | raw[7] << 8
    pdata = int.from_bytes(raw[8:16], 'little')
    direction = 'IN ' if bm & 0x80 else 'OUT'
    unit, iface = wIndex >> 8, wIndex & 0xFF
    sel = wValue >> 8
    head = 'REQ %s req=0x%02x unit=%d iface=%d sel=0x%02x len=%d' % (direction, br, unit, iface, sel, wLength)
    if bm & 0x80:
        arm_return(frame, head, pdata, wLength)
    else:
        log('%s data=%s' % (head, mem(proc, pdata, wLength)))
    return False

def named(label):
    def cb(frame, bp_loc, d):
        proc = frame.GetThread().GetProcess()
        log('CALL %s x1=0x%x x2=0x%x x3=0x%x' % (label, reg(frame, 'x1'), reg(frame, 'x2'), reg(frame, 'x3')))
        return False
    return cb

NAMES = [
    'MacUVCCameraController::EnableAutoExposure', 'MacUVCCameraController::EnableAutoFocus',
    'MacUVCCameraController::SetShutterSpeed', 'MacUVCCameraController::SetPanTiltAbsolute',
    'MacUVCCameraController::SetZoomAbsolute', 'MacUVCCameraController::SetPowerLineFrequency',
    'MacUVCCameraController::SetBrightnessValue', 'MacUVCCameraController::SetWhitebalanceTemperatureMode',
    'MacUVCCameraController::SendCommand', 'MacUVCCameraController::GetCommand',
    'UVCCameraExtendControllerImp::SetData', 'UVCCameraExtendControllerImp::EnableVerticalScreen',
    'UVCCameraExtendControllerImp::EnableLowResolution', 'UVCCameraExtendControllerImp::EnableSimpleClassMode',
    'UVCCameraExtendControllerImp::SwitchUVCMode', 'UVCCameraExtendControllerImp::SwitchPhotoMode',
]

def __lldb_init_module(debugger, internal_dict):
    t = debugger.GetSelectedTarget()
    bp = t.BreakpointCreateByRegex('SendControllerRequeset')
    bp.SetScriptCallbackFunction('usbtrace2.request')
    log('breakpoint SendControllerRequeset -> %d locations' % bp.GetNumLocations())
    import sys
    mod = sys.modules['usbtrace2']
    for i, n in enumerate(NAMES):
        b = t.BreakpointCreateByRegex(n.replace('::', '::'))
        fn = 'cb_%d' % i
        setattr(mod, fn, named(n))
        b.SetScriptCallbackFunction('usbtrace2.' + fn)
        log('breakpoint %s -> %d locations' % (n, b.GetNumLocations()))
