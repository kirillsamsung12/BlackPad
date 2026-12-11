using System.Buffers.Binary;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;

namespace BlackPadServer;

public sealed partial class UsbMuxBridge : IDisposable
{
    private const string UsbMuxHost = "127.0.0.1";
    private const int UsbMuxPort = 27015;
    private const uint ProtocolPlist = 1;
    private const uint MessagePlist = 8;

    private readonly CancellationTokenSource _cts = new();
    private uint _tag = 1;

    public event Action<ReadOnlyMemory<byte>, string>? OnPacketReceived;
    public event Action<string>? OnStatusChanged;

    public void Start()
    {
        _ = Task.Run(() => RunLoop(_cts.Token));
    }

    private async Task RunLoop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                int? deviceId = await FindFirstDeviceIdAsync(ct);
                if (deviceId is null)
                {
                    await Task.Delay(2000, ct);
                    continue;
                }

                await ConnectAndStreamAsync(deviceId.Value, ct);
            }
            catch (OperationCanceledException) { break; }
            catch
            {
                await Task.Delay(2000, ct).ConfigureAwait(false);
            }
        }
    }

    private async Task<int?> FindFirstDeviceIdAsync(CancellationToken ct)
    {
        using var client = new TcpClient();
        await client.ConnectAsync(UsbMuxHost, UsbMuxPort, ct);
        NetworkStream stream = client.GetStream();

        string plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>MessageType</key>
                <string>ListDevices</string>
                <key>ClientVersionString</key>
                <string>BlackPadServer</string>
                <key>ProgName</key>
                <string>BlackPadServer</string>
            </dict>
            </plist>
            """;

        await SendMuxPacketAsync(stream, plist, ct);
        string? response = await ReadMuxPlistAsync(stream, ct);
        if (response is null)
            return null;

        var match = DeviceIdRegex().Match(response);
        if (match.Success && int.TryParse(match.Groups[1].Value, out int id))
            return id;

        return null;
    }

    private async Task ConnectAndStreamAsync(int deviceId, CancellationToken ct)
    {
        using var client = new TcpClient { NoDelay = true };
        await client.ConnectAsync(UsbMuxHost, UsbMuxPort, ct);
        NetworkStream stream = client.GetStream();

        ushort portBe = (ushort)((NetworkServer.DataPort >> 8) | ((NetworkServer.DataPort & 0xFF) << 8));
        string plist = $"""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>MessageType</key>
                <string>Connect</string>
                <key>DeviceID</key>
                <integer>{deviceId}</integer>
                <key>PortNumber</key>
                <integer>{portBe}</integer>
                <key>ClientVersionString</key>
                <string>BlackPadServer</string>
                <key>ProgName</key>
                <string>BlackPadServer</string>
            </dict>
            </plist>
            """;

        await SendMuxPacketAsync(stream, plist, ct);
        string? reply = await ReadMuxPlistAsync(stream, ct);
        if (reply is null || !reply.Contains("<integer>0</integer>", StringComparison.Ordinal))
            return;

        OnStatusChanged?.Invoke("Подключено (USB)");

        var lenBuf = new byte[2];
        while (!ct.IsCancellationRequested)
        {
            if (!await NetworkServer.ReadExactAsync(stream, lenBuf, ct))
                break;

            ushort len = BinaryPrimitives.ReadUInt16LittleEndian(lenBuf);
            if (len == 0 || len > 8192)
                break;

            var payload = new byte[len];
            if (!await NetworkServer.ReadExactAsync(stream, payload, ct))
                break;

            OnPacketReceived?.Invoke(payload, "USB");
        }
    }

    private async Task SendMuxPacketAsync(NetworkStream stream, string plistXml, CancellationToken ct)
    {
        byte[] body = Encoding.UTF8.GetBytes(plistXml);
        byte[] header = new byte[16];
        BinaryPrimitives.WriteUInt32LittleEndian(header.AsSpan(0, 4), (uint)(16 + body.Length));
        BinaryPrimitives.WriteUInt32LittleEndian(header.AsSpan(4, 4), ProtocolPlist);
        BinaryPrimitives.WriteUInt32LittleEndian(header.AsSpan(8, 4), MessagePlist);
        BinaryPrimitives.WriteUInt32LittleEndian(header.AsSpan(12, 4), _tag++);

        await stream.WriteAsync(header, ct);
        await stream.WriteAsync(body, ct);
    }

    private static async Task<string?> ReadMuxPlistAsync(NetworkStream stream, CancellationToken ct)
    {
        var header = new byte[16];
        if (!await NetworkServer.ReadExactAsync(stream, header, ct))
            return null;

        uint totalLen = BinaryPrimitives.ReadUInt32LittleEndian(header.AsSpan(0, 4));
        if (totalLen < 16 || totalLen > 1024 * 1024)
            return null;

        int bodyLen = (int)(totalLen - 16);
        var body = new byte[bodyLen];
        if (!await NetworkServer.ReadExactAsync(stream, body, ct))
            return null;

        return Encoding.UTF8.GetString(body);
    }

    [GeneratedRegex(@"<key>DeviceID</key>\s*<integer>(\d+)</integer>")]
    private static partial Regex DeviceIdRegex();

    public void Dispose()
    {
        _cts.Cancel();
        _cts.Dispose();
    }
}
