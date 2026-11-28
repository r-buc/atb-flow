# Minimal Tasmota `webserver` module stub for standalone Berry tests of webui.be.
# Test API: webserver.dispatch(method, path [, args]) -> {"code", "mime", "body"}

var _m = module('webserver')
_m.HTTP_GET    = 1
_m.HTTP_POST   = 2
_m.BUTTON_MAIN = 0

var _st = {'routes': {}, 'buf': '', 'code': 200, 'mime': 'text/html', 'args': {}, 'privileged': true}

_m.on = def(path, cb, method) _st['routes'][str(method) + path] = cb end
_m.check_privileged_access = def() return _st['privileged'] end
_m.set_privileged = def(v) _st['privileged'] = v end
_m.arg = def(name) return _st['args'].find(name, '') end
_m.html_escape = def(s)
    import string
    s = string.replace(str(s), "&", "&amp;")
    s = string.replace(s, "<", "&lt;")
    return string.replace(s, ">", "&gt;")
end
_m.content_start = def(title) _st['buf'] = '' _st['code'] = 200 _st['mime'] = 'text/html' end
_m.content_send_style = def() end
_m.content_send = def(html) _st['buf'] += str(html) end
_m.content_button = def(btn) end
_m.content_stop = def() end
_m.content_open = def(code, mime) _st['buf'] = '' _st['code'] = code _st['mime'] = mime end
_m.content_close = def() end

_m.dispatch = def(method, path, args)
    _st['buf'] = ''
    _st['code'] = 200
    _st['args'] = args != nil ? args : {}
    var cb = _st['routes'].find(str(method) + path)
    if cb == nil return {'code': 404, 'mime': 'text/plain', 'body': ''} end
    cb()
    return {'code': _st['code'], 'mime': _st['mime'], 'body': _st['buf']}
end

return _m
