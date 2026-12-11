using System.Diagnostics;
using System.Runtime.InteropServices;

namespace BlackPadServer;

public sealed class NativeInput
{
    private readonly object _lock = new();
    private float _moveAccX;
    private float _moveAccY;
    private float _scrollAccX;
    private float _scrollAccY;
    private float _zoomAcc;
    private long _lastMoveTicks;
    private long _lastScrollTicks;

    private const uint INPUT_MOUSE = 0;
    private const uint INPUT_KEYBOARD = 1;

    private const uint MOUSEEVENTF_MOVE = 0x0001;
    private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
    private const uint MOUSEEVENTF_LEFTUP = 0x0004;
    private const uint MOUSEEVENTF_RIGHTDOWN = 0x0008;
    private const uint MOUSEEVENTF_RIGHTUP = 0x0010;
    private const uint MOUSEEVENTF_MIDDLEDOWN = 0x0020;
    private const uint MOUSEEVENTF_MIDDLEUP = 0x0040;
    private const uint MOUSEEVENTF_WHEEL = 0x0800;
    private const uint MOUSEEVENTF_HWHEEL = 0x1000;

    private const uint KEYEVENTF_KEYUP = 0x0002;
    private const uint KEYEVENTF_UNICODE = 0x0004;

    private const ushort VK_BACK = 0x08;
    private const ushort VK_TAB = 0x09;
    private const ushort VK_RETURN = 0x0D;
    private const ushort VK_SHIFT = 0x10;
    private const ushort VK_CONTROL = 0x11;
    private const ushort VK_MENU = 0x12; // Alt
    private const ushort VK_LEFT = 0x25;
    private const ushort VK_RIGHT = 0x27;
    private const ushort VK_D = 0x44;
    private const ushort VK_LWIN = 0x5B;

    [StructLayout(LayoutKind.Sequential)]
    private struct INPUT
    {
        public uint type;
        public InputUnion u;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MOUSEINPUT mi;
        [FieldOffset(0)] public KEYBDINPUT ki;
        [FieldOffset(0)] public HARDWAREINPUT hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MOUSEINPUT
    {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public nuint dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KEYBDINPUT
    {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public nuint dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HARDWAREINPUT
    {
        public uint uMsg;
        public ushort wParamL;
        public ushort wParamH;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

    private static readonly int InputSize = Marshal.SizeOf<INPUT>();

    public void MoveMouse(float dx, float dy)
    {
        int ix, iy;
        long now = Stopwatch.GetTimestamp();
        lock (_lock)
        {
            if (_lastMoveTicks != 0 && Stopwatch.GetElapsedTime(_lastMoveTicks, now).TotalMilliseconds > 150)
            {
                _moveAccX = 0;
                _moveAccY = 0;
            }
            _lastMoveTicks = now;

            _moveAccX += dx;
            _moveAccY += dy;
            ix = (int)MathF.Round(_moveAccX, MidpointRounding.AwayFromZero);
            iy = (int)MathF.Round(_moveAccY, MidpointRounding.AwayFromZero);
            _moveAccX -= ix;
            _moveAccY -= iy;
        }

        if (ix == 0 && iy == 0)
            return;

        var inputs = new[]
        {
            new INPUT
            {
                type = INPUT_MOUSE,
                u = new InputUnion
                {
                    mi = new MOUSEINPUT
                    {
                        dx = ix,
                        dy = iy,
                        dwFlags = MOUSEEVENTF_MOVE
                    }
                }
            }
        };
        SendInput(1, inputs, InputSize);
    }

    public void MouseButton(byte button, byte action)
    {
        (uint downFlag, uint upFlag) = button switch
        {
            0 => (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
            1 => (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
            2 => (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP),
            _ => (0u, 0u)
        };

        if (downFlag == 0)
            return;

        if (action == 2)
        {
            var inputs = new[]
            {
                MakeMouseFlag(downFlag),
                MakeMouseFlag(upFlag)
            };
            SendInput((uint)inputs.Length, inputs, InputSize);
        }
        else
        {
            uint flag = action == 1 ? downFlag : upFlag;
            SendInput(1, [MakeMouseFlag(flag)], InputSize);
        }
    }

    public void Scroll(float dx, float dy)
    {
        int ix, iy;
        long now = Stopwatch.GetTimestamp();
        lock (_lock)
        {
            if (_lastScrollTicks != 0 && Stopwatch.GetElapsedTime(_lastScrollTicks, now).TotalMilliseconds > 200)
            {
                _scrollAccX = 0;
                _scrollAccY = 0;
            }
            _lastScrollTicks = now;

            _scrollAccX += dx * 18f;
            _scrollAccY += dy * 18f;
            ix = (int)MathF.Round(_scrollAccX, MidpointRounding.AwayFromZero);
            iy = (int)MathF.Round(_scrollAccY, MidpointRounding.AwayFromZero);
            _scrollAccX -= ix;
            _scrollAccY -= iy;
        }

        if (ix == 0 && iy == 0)
            return;

        var list = new List<INPUT>(2);
        if (iy != 0)
        {
            list.Add(new INPUT
            {
                type = INPUT_MOUSE,
                u = new InputUnion
                {
                    mi = new MOUSEINPUT
                    {
                        mouseData = unchecked((uint)iy),
                        dwFlags = MOUSEEVENTF_WHEEL
                    }
                }
            });
        }

        if (ix != 0)
        {
            list.Add(new INPUT
            {
                type = INPUT_MOUSE,
                u = new InputUnion
                {
                    mi = new MOUSEINPUT
                    {
                        mouseData = unchecked((uint)ix),
                        dwFlags = MOUSEEVENTF_HWHEEL
                    }
                }
            });
        }

        var arr = list.ToArray();
        SendInput((uint)arr.Length, arr, InputSize);
    }

    public void PinchZoom(float delta)
    {
        int wheelStep;
        lock (_lock)
        {
            _zoomAcc += delta * 120f;
            wheelStep = (int)MathF.Truncate(_zoomAcc);
            _zoomAcc -= wheelStep;
        }

        if (wheelStep == 0)
            return;

        var inputs = new[]
        {
            MakeKey(VK_CONTROL, keyUp: false),
            new INPUT
            {
                type = INPUT_MOUSE,
                u = new InputUnion
                {
                    mi = new MOUSEINPUT
                    {
                        mouseData = unchecked((uint)wheelStep),
                        dwFlags = MOUSEEVENTF_WHEEL
                    }
                }
            },
            MakeKey(VK_CONTROL, keyUp: true)
        };
        SendInput((uint)inputs.Length, inputs, InputSize);
    }

    public void TriggerGesture(byte gestureId, bool macStyle)
    {
        switch (gestureId)
        {
            case 1: // 3-finger swipe up -> Task View (Win+Tab)
                SendKeyCombo([VK_LWIN, VK_TAB]);
                break;
            case 2: // 3-finger swipe down -> Show Desktop (Win+D)
                SendKeyCombo([VK_LWIN, VK_D]);
                break;
            case 3: // 3-finger swipe left
                if (macStyle)
                    SendKeyCombo([VK_LWIN, VK_CONTROL, VK_RIGHT]);
                else
                    SendKeyCombo([VK_MENU, VK_SHIFT, VK_TAB]);
                break;
            case 4: // 3-finger swipe right
                if (macStyle)
                    SendKeyCombo([VK_LWIN, VK_CONTROL, VK_LEFT]);
                else
                    SendKeyCombo([VK_MENU, VK_TAB]);
                break;
            case 5: // 4-finger swipe left -> next virtual desktop
                SendKeyCombo([VK_LWIN, VK_CONTROL, VK_RIGHT]);
                break;
            case 6: // 4-finger swipe right -> prev virtual desktop
                SendKeyCombo([VK_LWIN, VK_CONTROL, VK_LEFT]);
                break;
            case 7: // 3-finger tap -> Middle click
                MouseButton(2, 2);
                break;
        }
    }

    public void SendUnicodeText(string text)
    {
        if (string.IsNullOrEmpty(text))
            return;

        var inputs = new List<INPUT>(text.Length * 2);
        foreach (char ch in text)
        {
            if (ch == '\r')
                continue;
            if (ch == '\n')
            {
                inputs.Add(MakeKey(VK_RETURN, keyUp: false));
                inputs.Add(MakeKey(VK_RETURN, keyUp: true));
                continue;
            }

            inputs.Add(new INPUT
            {
                type = INPUT_KEYBOARD,
                u = new InputUnion
                {
                    ki = new KEYBDINPUT
                    {
                        wVk = 0,
                        wScan = ch,
                        dwFlags = KEYEVENTF_UNICODE
                    }
                }
            });
            inputs.Add(new INPUT
            {
                type = INPUT_KEYBOARD,
                u = new InputUnion
                {
                    ki = new KEYBDINPUT
                    {
                        wVk = 0,
                        wScan = ch,
                        dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP
                    }
                }
            });
        }

        if (inputs.Count > 0)
        {
            const int chunkSize = 64;
            for (int offset = 0; offset < inputs.Count; offset += chunkSize)
            {
                int count = Math.Min(chunkSize, inputs.Count - offset);
                var chunk = inputs.GetRange(offset, count).ToArray();
                SendInput((uint)chunk.Length, chunk, InputSize);
            }
        }
    }

    public void SendVirtualKey(ushort vk, byte action)
    {
        if (action == 2)
        {
            var inputs = new[]
            {
                MakeKey(vk, keyUp: false),
                MakeKey(vk, keyUp: true)
            };
            SendInput(2, inputs, InputSize);
        }
        else
        {
            SendInput(1, [MakeKey(vk, keyUp: action == 0)], InputSize);
        }
    }

    private static void SendKeyCombo(ushort[] keys)
    {
        var inputs = new INPUT[keys.Length * 2];
        for (int i = 0; i < keys.Length; i++)
            inputs[i] = MakeKey(keys[i], keyUp: false);
        for (int i = 0; i < keys.Length; i++)
            inputs[keys.Length + i] = MakeKey(keys[keys.Length - 1 - i], keyUp: true);

        SendInput((uint)inputs.Length, inputs, InputSize);
    }

    private static INPUT MakeMouseFlag(uint flags) => new()
    {
        type = INPUT_MOUSE,
        u = new InputUnion { mi = new MOUSEINPUT { dwFlags = flags } }
    };

    private static INPUT MakeKey(ushort vk, bool keyUp) => new()
    {
        type = INPUT_KEYBOARD,
        u = new InputUnion
        {
            ki = new KEYBDINPUT
            {
                wVk = vk,
                dwFlags = keyUp ? KEYEVENTF_KEYUP : 0
            }
        }
    };
}
