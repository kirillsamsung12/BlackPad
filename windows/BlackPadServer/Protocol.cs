using System.Buffers.Binary;
using System.Text;

namespace BlackPadServer;

public enum PacketType : byte
{
    MouseMove = 0x01,
    MouseButton = 0x02,
    Scroll = 0x03,
    PinchZoom = 0x04,
    Gesture = 0x05,
    TextUnicode = 0x06,
    SpecialKey = 0x07,
    Ping = 0x08
}

public static class Protocol
{
    public const byte Magic0 = 0x42; // 'B'
    public const byte Magic1 = 0x50; // 'P'
    public const byte Version = 0x01;
    public const int HeaderSize = 4;

    public static bool TryDispatch(ReadOnlySpan<byte> data, NativeInput input, float sensitivity, bool macStyleGestures)
    {
        if (data.Length < HeaderSize)
            return false;

        if (data[0] != Magic0 || data[1] != Magic1 || data[2] != Version)
            return false;

        var type = (PacketType)data[3];
        var payload = data[HeaderSize..];

        switch (type)
        {
            case PacketType.MouseMove:
                if (payload.Length < 8) return false;
                float dx = BinaryPrimitives.ReadSingleLittleEndian(payload[..4]);
                float dy = BinaryPrimitives.ReadSingleLittleEndian(payload[4..8]);
                input.MoveMouse(dx * sensitivity, dy * sensitivity);
                return true;

            case PacketType.MouseButton:
                if (payload.Length < 2) return false;
                input.MouseButton(payload[0], payload[1]);
                return true;

            case PacketType.Scroll:
                if (payload.Length < 8) return false;
                float sdx = BinaryPrimitives.ReadSingleLittleEndian(payload[..4]);
                float sdy = BinaryPrimitives.ReadSingleLittleEndian(payload[4..8]);
                input.Scroll(sdx, sdy);
                return true;

            case PacketType.PinchZoom:
                if (payload.Length < 4) return false;
                float delta = BinaryPrimitives.ReadSingleLittleEndian(payload[..4]);
                input.PinchZoom(delta);
                return true;

            case PacketType.Gesture:
                if (payload.Length < 1) return false;
                input.TriggerGesture(payload[0], macStyleGestures);
                return true;

            case PacketType.TextUnicode:
                if (payload.Length < 2) return false;
                ushort byteLen = BinaryPrimitives.ReadUInt16LittleEndian(payload[..2]);
                if (payload.Length < 2 + byteLen) return false;
                string text = Encoding.Unicode.GetString(payload.Slice(2, byteLen));
                input.SendUnicodeText(text);
                return true;

            case PacketType.SpecialKey:
                if (payload.Length < 3) return false;
                ushort vk = BinaryPrimitives.ReadUInt16LittleEndian(payload[..2]);
                byte action = payload[2];
                input.SendVirtualKey(vk, action);
                return true;

            case PacketType.Ping:
                return true;

            default:
                return false;
        }
    }
}
