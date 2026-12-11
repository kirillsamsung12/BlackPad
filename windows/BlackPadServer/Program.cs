using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace BlackPadServer;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var mutex = new Mutex(true, "BlackPadServer_SingleInstance", out bool createdNew);
        if (!createdNew)
            return;

        ApplicationConfiguration.Initialize();
        Application.Run(new TrayAppContext());
    }
}

internal sealed class TrayAppContext : ApplicationContext
{
    private readonly NotifyIcon _trayIcon;
    private readonly ToolStripMenuItem _statusItem;
    private readonly ToolStripMenuItem _macPresetItem;
    private readonly ToolStripMenuItem _winPresetItem;
    private readonly NativeInput _input = new();
    private readonly NetworkServer _networkServer;
    private readonly UsbMuxBridge _usbBridge;
    private readonly SynchronizationContext _uiContext;

    private float _sensitivity = 1.0f;
    private bool _macStyleGestures = true;
    private string _lastSource = "Ожидание iPhone...";
    private DateTime _lastPacketUtc = DateTime.MinValue;

    public TrayAppContext()
    {
        _uiContext = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();

        _statusItem = new ToolStripMenuItem("Статус: Ожидание iPhone...") { Enabled = false };
        var ipText = GetLocalIPv4();
        var ipItem = new ToolStripMenuItem($"IP ПК: {ipText} (копировать)");
        ipItem.Click += (_, _) => Clipboard.SetText(ipText);

        _macPresetItem = new ToolStripMenuItem("Как на Mac (рабочие столы 3 пальца)") { Checked = true };
        _winPresetItem = new ToolStripMenuItem("Как в Windows (Alt+Tab 3 пальца)") { Checked = false };
        _macPresetItem.Click += (_, _) => SetGesturePreset(true);
        _winPresetItem.Click += (_, _) => SetGesturePreset(false);

        var sensitivityMenu = new ToolStripMenuItem("Чувствительность");
        foreach (float val in new[] { 0.6f, 0.8f, 1.0f, 1.35f, 1.8f })
        {
            float captured = val;
            var item = new ToolStripMenuItem($"{val:0.##}x") { Checked = Math.Abs(val - _sensitivity) < 0.01f };
            item.Click += (_, _) =>
            {
                _sensitivity = captured;
                foreach (ToolStripMenuItem sub in sensitivityMenu.DropDownItems)
                    sub.Checked = ReferenceEquals(sub, item);
            };
            sensitivityMenu.DropDownItems.Add(item);
        }

        var exitItem = new ToolStripMenuItem("Выход");
        exitItem.Click += (_, _) => ExitThread();

        var menu = new ContextMenuStrip();
        menu.Items.Add(_statusItem);
        menu.Items.Add(ipItem);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(_macPresetItem);
        menu.Items.Add(_winPresetItem);
        menu.Items.Add(sensitivityMenu);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(exitItem);

        _trayIcon = new NotifyIcon
        {
            Icon = CreateTrayIcon(),
            Text = "BlackPad Server",
            ContextMenuStrip = menu,
            Visible = true
        };

        _networkServer = new NetworkServer();
        _networkServer.OnPacketReceived += HandlePacket;
        _networkServer.OnStatusChanged += UpdateStatus;
        _networkServer.Start();

        _usbBridge = new UsbMuxBridge();
        _usbBridge.OnPacketReceived += HandlePacket;
        _usbBridge.OnStatusChanged += UpdateStatus;
        _usbBridge.Start();
    }

    private void HandlePacket(ReadOnlyMemory<byte> data, string source)
    {
        Protocol.TryDispatch(data.Span, _input, _sensitivity, _macStyleGestures);

        var now = DateTime.UtcNow;
        if (source != _lastSource || (now - _lastPacketUtc).TotalSeconds > 3)
        {
            _lastSource = source;
            _lastPacketUtc = now;
            UpdateStatus($"Подключено: {source}");
        }
    }

    private void UpdateStatus(string text)
    {
        _uiContext.Post(_ =>
        {
            _statusItem.Text = $"Статус: {text}";
            _trayIcon.Text = text.Length <= 60 ? $"BlackPad: {text}" : "BlackPad Server";
        }, null);
    }

    private void SetGesturePreset(bool macStyle)
    {
        _macStyleGestures = macStyle;
        _macPresetItem.Checked = macStyle;
        _winPresetItem.Checked = !macStyle;
    }

    private static string GetLocalIPv4()
    {
        try
        {
            string? fallback = null;
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up)
                    continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback ||
                    ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel)
                    continue;

                string name = ni.Name + " " + ni.Description;
                if (name.Contains("tun", StringComparison.OrdinalIgnoreCase) ||
                    name.Contains("tap", StringComparison.OrdinalIgnoreCase) ||
                    name.Contains("wireguard", StringComparison.OrdinalIgnoreCase) ||
                    name.Contains("tailscale", StringComparison.OrdinalIgnoreCase) ||
                    name.Contains("vethernet", StringComparison.OrdinalIgnoreCase) ||
                    name.Contains("virtual", StringComparison.OrdinalIgnoreCase))
                    continue;

                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork)
                        continue;
                    string ip = ua.Address.ToString();
                    if (ip.StartsWith("169.254.", StringComparison.Ordinal))
                        continue;
                    if (ip.StartsWith("192.168.", StringComparison.Ordinal) || ip.StartsWith("10.", StringComparison.Ordinal))
                        return ip;
                    fallback ??= ip;
                }
            }
            if (fallback is not null)
                return fallback;
        }
        catch { }

        try
        {
            using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, 0);
            socket.Connect("8.8.8.8", 65530);
            if (socket.LocalEndPoint is IPEndPoint endPoint)
                return endPoint.Address.ToString();
        }
        catch { }

        return "127.0.0.1";
    }

    private static Icon CreateTrayIcon()
    {
        using var bmp = new Bitmap(32, 32);
        using var g = Graphics.FromImage(bmp);
        g.Clear(Color.Transparent);
        using var bgBrush = new SolidBrush(Color.FromArgb(24, 24, 27));
        using var borderPen = new Pen(Color.FromArgb(80, 220, 120), 2f);
        using var dotBrush = new SolidBrush(Color.FromArgb(80, 220, 120));
        g.FillRectangle(bgBrush, 3, 2, 26, 28);
        g.DrawRectangle(borderPen, 3, 2, 26, 28);
        g.FillEllipse(dotBrush, 13, 13, 6, 6);
        return Icon.FromHandle(bmp.GetHicon());
    }

    protected override void ExitThreadCore()
    {
        _trayIcon.Visible = false;
        _trayIcon.Dispose();
        _networkServer.Dispose();
        _usbBridge.Dispose();
        base.ExitThreadCore();
    }
}
