using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace BlackPadServer;

public sealed class NetworkServer : IDisposable
{
    public const int DataPort = 42420;
    public const int DiscoveryPort = 42421;

    private readonly CancellationTokenSource _cts = new();
    private readonly UdpClient _udpData;
    private readonly UdpClient _udpDiscovery;
    private readonly TcpListener _tcpListener;

    public event Action<ReadOnlyMemory<byte>, string>? OnPacketReceived;
    public event Action<string>? OnStatusChanged;

    public NetworkServer()
    {
        _udpData = new UdpClient(DataPort);
        _udpDiscovery = new UdpClient(DiscoveryPort) { EnableBroadcast = true };
        _tcpListener = new TcpListener(IPAddress.Any, DataPort);
        _tcpListener.Start();
    }

    public void Start()
    {
        _ = Task.Run(() => RunUdpDataLoop(_cts.Token));
        _ = Task.Run(() => RunDiscoveryLoop(_cts.Token));
        _ = Task.Run(() => RunTcpAcceptLoop(_cts.Token));
    }

    private async Task RunUdpDataLoop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var res = await _udpData.ReceiveAsync(ct);
                OnPacketReceived?.Invoke(res.Buffer, $"Wi-Fi ({res.RemoteEndPoint.Address})");
            }
            catch (OperationCanceledException) { break; }
            catch { await Task.Delay(50, ct).ConfigureAwait(false); }
        }
    }

    private async Task RunDiscoveryLoop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var res = await _udpDiscovery.ReceiveAsync(ct);
                string msg = Encoding.ASCII.GetString(res.Buffer).Trim();
                if (msg == "BLACKPAD_DISCOVER")
                {
                    byte[] reply = Encoding.ASCII.GetBytes($"BLACKPAD_HERE|{Environment.MachineName}|{DataPort}");
                    await _udpDiscovery.SendAsync(reply, res.RemoteEndPoint, ct);
                    OnStatusChanged?.Invoke($"Обнаружен iPhone ({res.RemoteEndPoint.Address})");
                }
            }
            catch (OperationCanceledException) { break; }
            catch { await Task.Delay(100, ct).ConfigureAwait(false); }
        }
    }

    private async Task RunTcpAcceptLoop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                TcpClient client = await _tcpListener.AcceptTcpClientAsync(ct);
                _ = Task.Run(() => HandleTcpClient(client, ct), ct);
            }
            catch (OperationCanceledException) { break; }
            catch { await Task.Delay(100, ct).ConfigureAwait(false); }
        }
    }

    private async Task HandleTcpClient(TcpClient client, CancellationToken ct)
    {
        using (client)
        {
            client.NoDelay = true;
            var remote = client.Client.RemoteEndPoint?.ToString() ?? "TCP";
            OnStatusChanged?.Invoke($"Подключено ({remote})");
            NetworkStream stream = client.GetStream();
            var lenBuf = new byte[2];

            while (!ct.IsCancellationRequested)
            {
                if (!await ReadExactAsync(stream, lenBuf, ct))
                    break;

                ushort len = BinaryPrimitives.ReadUInt16LittleEndian(lenBuf);
                if (len == 0 || len > 8192)
                    break;

                var payload = new byte[len];
                if (!await ReadExactAsync(stream, payload, ct))
                    break;

                OnPacketReceived?.Invoke(payload, $"Wi-Fi TCP ({remote})");
            }
        }
    }

    public static async Task<bool> ReadExactAsync(Stream stream, byte[] buffer, CancellationToken ct)
    {
        int offset = 0;
        while (offset < buffer.Length)
        {
            int read = await stream.ReadAsync(buffer.AsMemory(offset, buffer.Length - offset), ct);
            if (read == 0)
                return false;
            offset += read;
        }
        return true;
    }

    public void Dispose()
    {
        _cts.Cancel();
        _udpData.Dispose();
        _udpDiscovery.Dispose();
        _tcpListener.Stop();
        _cts.Dispose();
    }
}
