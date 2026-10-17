import lldb, time

LOG = open('/tmp/ma/trace.log', 'a')
pending = {}   # thread id -> info for the return breakpoint

def log(s):
    LOG.write('%.3f %s\n' % (time.time() % 10000, s)); LOG.flush()

def mem(proc, addr, n):
    if not addr or n <= 0 or n > 4096: return '<none>'
    err = lldb.SBError()
    d = proc.ReadMemory(addr, n, err)
    return d.hex() if err.Success() and d else '<unreadable>'

def reg(frame, name):
    return frame.FindRegister(name).GetValueAsUnsigned()

def ret_bp(frame, bp_loc, d):
    t = frame.GetThread().GetThreadID()
    info = pending.pop(t, None)
    if info:
        proc = frame.GetThread().GetProcess()
        log('%s -> %s' % (info[0], mem(proc, info[1], info[2])))
    return False

def arm_return(frame, label, addr, n):
    lr = reg(frame, 'lr')
    pending[frame.GetThread().GetThreadID()] = (label, addr, n)
    bp = frame.GetThread().GetProcess().GetTarget().BreakpointCreateByAddress(lr)
    bp.SetOneShot(True)
    bp.SetScriptCallbackFunction('trace.ret_bp')

def set_feature(frame, bp_loc, d):          # MacHidIO::setFeature(this, buf, len)
    proc = frame.GetThread().GetProcess(); buf = reg(frame, 'x1'); n = reg(frame, 'x2') & 0xFFFFFFFF
    log('HID SET feature len=%d: %s' % (n, mem(proc, buf, n)))
    return False

def get_feature(frame, bp_loc, d):          # MacHidIO::getFeature(this, buf, len)
    buf = reg(frame, 'x1'); n = reg(frame, 'x2') & 0xFFFFFFFF
    arm_return(frame, 'HID GET feature len=%d' % n, buf, n)
    return False

def encrypt(frame, bp_loc, d):              # Crypto::encrypt(this, buf, len, key)
    proc = frame.GetThread().GetProcess(); buf = reg(frame, 'x1'); n = reg(frame, 'x2') & 0xFFFFFFFF; k = reg(frame, 'x3') & 0xFFFFFFFF
    log('CRYPTO encrypt plain(len=%d key=%d): %s' % (n, k, mem(proc, buf, n)))
    arm_return(frame, 'CRYPTO encrypt cipher', buf, n)
    return False

def decrypt(frame, bp_loc, d):              # Crypto::decrypt(this, buf, len)
    proc = frame.GetThread().GetProcess(); buf = reg(frame, 'x1'); n = reg(frame, 'x2') & 0xFFFFFFFF
    log('CRYPTO decrypt cipher(len=%d): %s' % (n, mem(proc, buf, n)))
    arm_return(frame, 'CRYPTO decrypt plain', buf, n)
    return False

def set_common_key(frame, bp_loc, d):       # setCommonKey(vector<uchar>) passed by pointer
    proc = frame.GetThread().GetProcess(); v = reg(frame, 'x1')
    err = lldb.SBError()
    begin = proc.ReadPointerFromMemory(v, err); end = proc.ReadPointerFromMemory(v + 8, err)
    log('CRYPTO setCommonKey: %s' % mem(proc, begin, end - begin))
    return False

def cpi_edit(frame, bp_loc, d):             # DataBase::Cpi::editValues(this, ushort profile, ushort* values, uchar count, void*)
    proc = frame.GetThread().GetProcess()
    profile = reg(frame, 'x1') & 0xFFFF; vals = reg(frame, 'x2'); count = reg(frame, 'x3') & 0xFF
    log('DB Cpi::editValues profile=%d count=%d values(le16)=%s' % (profile, count, mem(proc, vals, count * 2)))
    return False

def generic(name):
    def cb(frame, bp_loc, d):
        regs = ' '.join('x%d=%x' % (i, reg(frame, 'x%d' % i)) for i in range(1, 5))
        log('CALL %s %s' % (name, regs))
        return False
    return cb

HOOKS = [
    ('_ZN2Io8MacHidIO10setFeatureEPvj', 'set_feature'), ('_ZN2io8MacHidIO10setFeatureEPvj', 'set_feature'),
    ('_ZN2Io8MacHidIO10getFeatureEPvj', 'get_feature'), ('_ZN2io8MacHidIO10getFeatureEPvj', 'get_feature'),
    ('_ZN6IstPro6Crypto7encryptEPhjj', 'encrypt'), ('_ZN6IstPro6Crypto6decryptEPhj', 'decrypt'),
    ('_ZN6IstPro6Crypto12setCommonKeyENSt3__16vectorIhNS1_9allocatorIhEEEE', 'set_common_key'),
    ('_ZN8DataBase3Cpi10editValuesEtPKthPv', 'cpi_edit'),
]

def setup(debugger, command, result, internal_dict):
    target = debugger.GetSelectedTarget()
    for sym, fn in HOOKS:
        bp = target.BreakpointCreateByName(sym)
        bp.SetScriptCallbackFunction('trace.' + fn)
    for sym in ['_ZN6Report12DeviceConfig17setHardwareConfigERN8Protocol22UnifiedReportMessengerENS1_2V116HardwareConfigIdEtPv',
                '_ZN6Report12DeviceConfig16setPropertyValueERN8Protocol22UnifiedReportMessengerEhtPv']:
        bp = target.BreakpointCreateByName(sym); bp.SetScriptCallbackFunction('trace.generic_' + ('cfg' if 'Hardware' in sym else 'prop'))
    log('hooks installed')

def generic_cfg(frame, bp_loc, d): return generic('setHardwareConfig')(frame, bp_loc, d)
def generic_prop(frame, bp_loc, d): return generic('setPropertyValue')(frame, bp_loc, d)

def __lldb_init_module(debugger, internal_dict):
    debugger.HandleCommand('command script add -f trace.setup trace_setup')
