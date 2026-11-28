"""Read Objective-C method names from this build's chained-pointer Mach-O."""
import json
import struct
import sys
from pathlib import Path


def inspect(path):
    data = Path(path).read_bytes()
    if struct.unpack_from('<I', data)[0] != 0xfeedfacf:
        raise ValueError('Expected a thin little-endian 64-bit Mach-O')
    segments, sections = [], {}
    offset = 32
    for _ in range(struct.unpack_from('<I', data, 16)[0]):
        command, size = struct.unpack_from('<II', data, offset)
        if command == 25:
            vm, length, file_offset, file_size = struct.unpack_from('<QQQQ', data, offset + 24)
            if file_size:
                segments.append((vm, length, file_offset))
            for index in range(struct.unpack_from('<I', data, offset + 64)[0]):
                entry = offset + 72 + index * 80
                name = data[entry:entry + 16].split(b'\0')[0].decode()
                sections[name] = struct.unpack_from('<QQI', data, entry + 32)
        offset += size
    base = segments[0][0]

    def pointer(value):
        if value and not base <= value < base + len(data):
            return (value & 0xfffffffff) + base
        return value

    def location(value):
        value = pointer(value)
        for vm, length, file_offset in segments:
            if vm <= value < vm + length:
                return file_offset + value - vm
        raise ValueError(hex(value))

    def read_pointer(value):
        return pointer(struct.unpack_from('<Q', data, location(value))[0])

    def string(value):
        start = location(value)
        return data[start:data.index(b'\0', start)].decode(errors='replace')

    classes = {}
    _, length, file_offset = sections['__objc_classlist']
    for index in range(0, length, 8):
        try:
            cls = pointer(struct.unpack_from('<Q', data, file_offset + index)[0])
            ro = read_pointer(cls + 32) & ~7
            name = string(read_pointer(ro + 24))
            methods = read_pointer(ro + 32)
            if not methods:
                continue
            flags, count = struct.unpack_from('<II', data, location(methods))
            entry_size = flags & 0xffff
            names = {}
            for method_index in range(count):
                address = methods + 8 + method_index * entry_size
                entry = location(address)
                if flags & 0x80000000:
                    name_address = address + struct.unpack_from('<i', data, entry)[0]
                    if not flags & 0x40000000:
                        name_address = read_pointer(name_address)
                    type_address = address + 4 + struct.unpack_from('<i', data, entry + 4)[0]
                else:
                    name_address = read_pointer(address)
                    type_address = read_pointer(address + 8)
                names[string(name_address)] = string(type_address)
            classes[name] = names
        except (ValueError, IndexError, struct.error):
            continue
    return classes


if __name__ == '__main__':
    classes = inspect(sys.argv[1])
    needles = sys.argv[2:]
    print(json.dumps({k: v for k, v in classes.items()
                      if not needles or any(n.lower() in k.lower() for n in needles)}, indent=2))
