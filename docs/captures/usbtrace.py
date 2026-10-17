import lldb, time

LOG = open('/tmp/ma/usbtrace.log', 'a')

def log(s):
    LOG.write('%s %s\n' % (time.strftime('%H:%M:%S') + ('.%03d' % (int(time.time() * 1000) % 1000)), s)); LOG.flush()

def mem(proc, addr, n):
    if not addr or n <= 0 or n > 4096: return '<none>'
    err = lldb.SBError()
    d = proc.ReadMemory(addr, n, err)
    return d.hex() if err.Success() and d else '<unreadable>'

def reg(frame, name):
    return frame.FindRegister(name).GetValueAsUnsigned()

pending = {}

def ret_bp(frame, bp_loc, d):
    t = frame.GetThread().GetThreadID()
    info = pending.pop(t, None)
    if info:
        proc = frame.GetThread().GetProcess()
        log('   <- %s: %s' % (info[0], mem(proc, info[1], info[2])))
    return False

def arm_return(frame, label, addr, n):
    lr = reg(frame, 'lr')
    pending[frame.GetThread().GetThreadID()] = (label, addr, n)
    bp = frame.GetThread().GetProcess().GetTarget().BreakpointCreateByAddress(lr)
    bp.SetOneShot(True)
    bp.SetScriptCallbackFunction('usbtrace.ret_bp')

# IOConnectCallStructMethod(connection, selector, inputStruct, inputStructCnt, outputStruct, outputStructCnt*)
def struct_method(frame, bp_loc, d):
    proc = frame.GetThread().GetProcess()
    sel = reg(frame, 'x1') & 0xFFFFFFFF; inp = reg(frame, 'x2'); n = reg(frame, 'x3')
    log('IOConnectCallStructMethod sel=%d in(%d)=%s' % (sel, n, mem(proc, inp, min(n, 128))))
    return False

# IOConnectCallMethod(connection, selector, input*, inputCnt, inputStruct, inputStructCnt, output*, outputCnt*, outputStruct, outputStructCnt*)
def call_method(frame, bp_loc, d):
    proc = frame.GetThread().GetProcess()
    sel = reg(frame, 'x1') & 0xFFFFFFFF
    scalars = reg(frame, 'x2'); sc = reg(frame, 'x3') & 0xFFFFFFFF
    st = reg(frame, 'x4'); stn = reg(frame, 'x5')
    log('IOConnectCallMethod sel=%d scalars(%d)=%s struct(%d)=%s' % (sel, sc, mem(proc, scalars, min(sc, 16) * 8), stn, mem(proc, st, min(stn, 128))))
    return False

def scalar_method(frame, bp_loc, d):
    proc = frame.GetThread().GetProcess()
    sel = reg(frame, 'x1') & 0xFFFFFFFF; inp = reg(frame, 'x2'); n = reg(frame, 'x3') & 0xFFFFFFFF
    log('IOConnectCallScalarMethod sel=%d scalars(%d)=%s' % (sel, n, mem(proc, inp, min(n, 16) * 8)))
    return False

def __lldb_init_module(debugger, internal_dict):
    t = debugger.GetSelectedTarget()
    for name, fn in (('IOConnectCallStructMethod', 'struct_method'), ('IOConnectCallMethod', 'call_method'), ('IOConnectCallScalarMethod', 'scalar_method')):
        bp = t.BreakpointCreateByName(name)
        bp.SetScriptCallbackFunction('usbtrace.' + fn)
        log('breakpoint %s -> %d locations' % (name, bp.GetNumLocations()))
