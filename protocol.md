# BlackPad Binary Protocol (v1)

All multi-byte integers and IEEE-754 floats are **little-endian**.

## Packet Header (4 bytes)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 0 | 2 | ASCII | Magic bytes `0x42, 0x50` (`"BP"`) |
| 2 | 1 | `uint8` | Protocol version `0x01` |
| 3 | 1 | `uint8` | Packet type |

## Packet Types

### `0x01` — MouseMove (12 bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 4 | `float32` | `dx` in logical points |
| 8 | 4 | `float32` | `dy` in logical points |

### `0x02` — MouseButton (6 bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 1 | `uint8` | `button`: `0` = Left, `1` = Right, `2` = Middle |
| 5 | 1 | `uint8` | `action`: `0` = Up, `1` = Down, `2` = Click |

### `0x03` — Scroll (12 bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 4 | `float32` | `dx` (horizontal wheel units) |
| 8 | 4 | `float32` | `dy` (vertical wheel units) |

### `0x04` — PinchZoom (8 bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 4 | `float32` | `delta` (positive = zoom in, negative = zoom out) |

### `0x05` — Gesture (5 bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 1 | `uint8` | `gestureId`: |
- `1`: 3-finger swipe up (`Win + Tab`)
- `2`: 3-finger swipe down (`Win + D`)
- `3`: 3-finger swipe left (Mac preset: `Win + Ctrl + Right`; Windows preset: `Alt + Shift + Tab`)
- `4`: 3-finger swipe right (Mac preset: `Win + Ctrl + Left`; Windows preset: `Alt + Tab`)
- `5`: 4-finger swipe left (`Win + Ctrl + Right`)
- `6`: 4-finger swipe right (`Win + Ctrl + Left`)
- `7`: 3-finger tap (Middle click)

### `0x06` — TextUnicode (6 + N bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 2 | `uint16` | `byteLen` (length of UTF-16LE payload in bytes) |
| 6 | `byteLen` | `bytes` | UTF-16LE encoded text |

### `0x07` — SpecialKey (7 bytes total)
| Offset | Size | Type | Description |
|--------|------|------|-------------|
| 4 | 2 | `uint16` | Windows Virtual-Key code (`vkCode`) |
| 6 | 1 | `uint8` | `action`: `0` = Up, `1` = Down, `2` = Tap |

### `0x08` — Ping (4 bytes total)
Keepalive / heartbeat packet.

## Transport Framing
- **Wi-Fi UDP (port `42420`)**: 1 datagram = 1 raw packet.
- **Wi-Fi Discovery UDP (port `42421`)**: iOS broadcasts ASCII `"BLACKPAD_DISCOVER"`, Windows replies ASCII `"BLACKPAD_HERE|<MachineName>|42420"`.
- **TCP / USB (`usbmuxd` -> iOS port `42420`)**: Length-prefixed frames: `[uint16 little-endian length][raw packet]`.
