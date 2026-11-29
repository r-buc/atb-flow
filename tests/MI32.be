# Mock MI32 Berry module for standalone unit testing of sensors.be.
# Tests populate global.mock_mi32 with [{"mac": "A4C138...", "name": "..."}].
import global

class MockMAC
    var hex

    def init(hex)
        self.hex = hex
    end

    def tohex()
        return self.hex
    end
end

def _devices()
    if global.mock_mi32 == nil
        global.mock_mi32 = []
    end
    return global.mock_mi32
end

var MI32 = module('MI32')

MI32.devices = def()
    return size(_devices())
end

MI32.get_MAC = def(slot)
    var dev = _devices()[slot]
    return dev == nil ? nil : MockMAC(dev["mac"])
end

MI32.get_name = def(slot)
    var dev = _devices()[slot]
    if dev == nil return "" end
    return dev["name"] != nil ? dev["name"] : "BTHOME"
end

return MI32
