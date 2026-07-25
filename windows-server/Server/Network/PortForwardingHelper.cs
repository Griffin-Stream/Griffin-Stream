using System.Net;
using System.Net.NetworkInformation;

namespace PCRemote.Server.Network;

public class PortForwardingHelper
{
    public static async Task<IPAddress?> GetPublicIPAsync()
    {
        // Try STUN first
        try
        {
            var endpoint = await NATTraversal.GetPublicEndpoint();
            if (endpoint != null)
            {
                return endpoint.Address;
            }
        }
        catch
        {
            // STUN failed, try fallback
        }

        // Fallback: Try to get public IP from a web service
        try
        {
            using var client = new HttpClient();
            client.Timeout = TimeSpan.FromSeconds(5);
            var response = await client.GetStringAsync("https://api.ipify.org");
            if (IPAddress.TryParse(response.Trim(), out var ip))
            {
                return ip;
            }
        }
        catch
        {
            // Fallback failed
        }

        return null;
    }

    /// <summary>
    /// Best LAN IPv4 for on-network clients. Prefers Ethernet/Wi‑Fi RFC1918 addresses and
    /// skips APIPA (169.254/16), loopback, and VPN/tunnel adapters (e.g. Tailscale) that often
    /// advertise fake high link speeds and would otherwise win a naive Speed sort — even when
    /// Tailscale is only half-up with a link-local address.
    /// </summary>
    public static IPAddress? GetLocalIPAddress()
    {
        try
        {
            IPAddress? best = null;
            var bestScore = int.MinValue;

            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;

                var props = ni.GetIPProperties();
                foreach (var uni in props.UnicastAddresses)
                {
                    var addr = uni.Address;
                    if (addr.AddressFamily != System.Net.Sockets.AddressFamily.InterNetwork) continue;
                    if (IPAddress.IsLoopback(addr)) continue;

                    var score = ScoreLocalCandidate(ni, addr, props);
                    if (score > bestScore)
                    {
                        bestScore = score;
                        best = addr;
                    }
                }
            }

            return best;
        }
        catch
        {
            // Error getting local IP
        }

        return null;
    }

    private static int ScoreLocalCandidate(NetworkInterface ni, IPAddress addr, IPInterfaceProperties props)
    {
        var bytes = addr.GetAddressBytes();
        // Never surface APIPA / failed-DHCP link-local as "the" LAN address.
        if (bytes[0] == 169 && bytes[1] == 254) return -10_000;

        var name = $"{ni.Name} {ni.Description}";
        var isTunnelName = name.Contains("Tailscale", StringComparison.OrdinalIgnoreCase)
            || name.Contains("WireGuard", StringComparison.OrdinalIgnoreCase)
            || name.Contains("Wintun", StringComparison.OrdinalIgnoreCase)
            || name.Contains("VPN", StringComparison.OrdinalIgnoreCase)
            || name.Contains("Hamachi", StringComparison.OrdinalIgnoreCase)
            || name.Contains("ZeroTier", StringComparison.OrdinalIgnoreCase)
            || name.Contains("Hyper-V", StringComparison.OrdinalIgnoreCase)
            || name.Contains("VirtualBox", StringComparison.OrdinalIgnoreCase)
            || name.Contains("VMware", StringComparison.OrdinalIgnoreCase)
            || name.Contains("vEthernet", StringComparison.OrdinalIgnoreCase);

        var isTunnelType = ni.NetworkInterfaceType is NetworkInterfaceType.Tunnel
            or NetworkInterfaceType.Ppp
            or NetworkInterfaceType.Unknown;

        // Tailscale / CGNAT 100.64/10 — fine as a secondary path, not the primary LAN tip.
        var isCgnat = bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;

        var isRfc1918 =
            bytes[0] == 10
            || (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31)
            || (bytes[0] == 192 && bytes[1] == 168);

        var hasGateway = props.GatewayAddresses.Any(g =>
            g.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork
            && !g.Address.Equals(IPAddress.Any));

        var score = 0;
        if (isRfc1918) score += 500;
        if (hasGateway) score += 200;

        score += ni.NetworkInterfaceType switch
        {
            NetworkInterfaceType.Ethernet => 100,
            NetworkInterfaceType.Wireless80211 => 80,
            NetworkInterfaceType.GigabitEthernet => 100,
            _ => 0
        };

        if (isTunnelName || isTunnelType || isCgnat) score -= 400;

        // Mild speed preference among real LAN NICs only (avoid 100 Gbps virtual tunnels).
        if (!isTunnelName && !isTunnelType && ni.Speed > 0)
            score += (int)Math.Min(ni.Speed / 1_000_000_000L, 20); // up to +20 for multi‑GbE

        return score;
    }

    public static void PrintPortForwardingInstructions(int port)
    {
        var localIP = GetLocalIPAddress();
        var publicIP = GetPublicIPAsync().GetAwaiter().GetResult();

        Console.WriteLine("\n=== Port Forwarding Setup ===");
        Console.WriteLine($"To allow connections from outside your network:");
        Console.WriteLine($"1. Log into your router's admin panel (usually 192.168.1.1 or 192.168.0.1)");
        Console.WriteLine($"2. Find 'Port Forwarding' or 'Virtual Server' settings");
        Console.WriteLine($"3. Add a new rule:");
        Console.WriteLine($"   - External Port: {port}");
        Console.WriteLine($"   - Internal Port: {port}");
        Console.WriteLine($"   - Protocol: TCP");
        if (localIP != null)
        {
            Console.WriteLine($"   - Internal IP: {localIP}");
        }
        else
        {
            Console.WriteLine($"   - Internal IP: [Your PC's local IP address]");
        }
        Console.WriteLine($"   - Description: PC Remote Server");
        Console.WriteLine($"4. Save the settings");
        
        if (publicIP != null)
        {
            Console.WriteLine($"\nYour public IP address: {publicIP}");
            Console.WriteLine($"After configuring port forwarding, connect using: {publicIP}:{port}");
        }
        else
        {
            Console.WriteLine($"\nNote: Could not detect public IP. You may need to check your router's status page.");
        }
        
        Console.WriteLine($"\nSecurity Note: Make sure your firewall allows incoming connections on port {port}");
        Console.WriteLine($"================================\n");
    }
}
