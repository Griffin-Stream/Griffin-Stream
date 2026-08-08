using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Win32;

namespace PCRemote.Server.Licensing;

public enum ServerTier : byte
{
    Free = 0,
    Pro = 1,
}

/// <summary>
/// Owns Free/Pro tier via Dodo Payments license keys. Activation is cached under
/// %APPDATA%/GriffinStream/license.dat and honored offline within a grace window.
/// </summary>
public static class LicenseManager
{
    private const string LiveBusinessId = "bus_0Nkln1j5fJXLnHMkEmlkA";
    private const string LiveProductId = "pdt_0NklwFD8UCdaK2ODuUTnR";
    private const string TestBusinessId = "bus_0Nkln1j5fJXLnHMkEmlkA";
    private const string TestProductId = "pdt_0Nklx1X2bXD2MSuD0WbJL";

    private const string SupportEmail = "griffinstream.app@gmail.com";
    private const int OfflineGraceDays = 30;

    private static readonly HttpClient Http = CreateHttpClient();
    private static readonly object _gate = new();
    private static readonly JsonSerializerOptions JsonOpts = new() { PropertyNameCaseInsensitive = true };

    public static ServerTier CurrentTier { get; private set; } = ServerTier.Free;

    /// <summary>Raised whenever the tier changes (e.g. after activation) so the UI/clients can update.</summary>
    public static event Action<ServerTier>? TierChanged;

    /// <summary>Human-readable reason for the current tier, for display in the UI/logs.</summary>
    public static string StatusText { get; private set; } = "Free";

    private static bool UseTestEnv =>
        string.Equals(Environment.GetEnvironmentVariable("GRIFFIN_DODO_ENV"), "test", StringComparison.OrdinalIgnoreCase);

    private static string ApiBase => UseTestEnv
        ? "https://test.dodopayments.com"
        : "https://live.dodopayments.com";

    private static string ExpectedBusinessId => UseTestEnv ? TestBusinessId : LiveBusinessId;
    private static string ExpectedProductId => UseTestEnv ? TestProductId : LiveProductId;

    private static string LicenseDir =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GriffinStream");

    private static string LicenseFile => Path.Combine(LicenseDir, "license.dat");

    private sealed class LicenseCache
    {
        public string LicenseKey { get; set; } = "";
        public string InstanceId { get; set; } = "";
        public string BusinessId { get; set; } = "";
        public string ProductId { get; set; } = "";
        public string Status { get; set; } = "";
        public DateTime ActivatedUtc { get; set; }
        public DateTime LastValidatedUtc { get; set; }
    }

    private static HttpClient CreateHttpClient()
    {
        var handler = new SocketsHttpHandler
        {
            SslOptions =
            {
                EnabledSslProtocols = System.Security.Authentication.SslProtocols.Tls12
                    | System.Security.Authentication.SslProtocols.Tls13,
            },
        };
        return new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(15) };
    }

    /// <summary>Validate a cached license online, or use it offline within the grace window.</summary>
    public static async Task InitializeAsync()
    {
        if (UseTestEnv)
            Console.WriteLine("[License] GRIFFIN_DODO_ENV=test — Dodo Test API (test key required).");

        var cache = LoadCache();
        if (cache == null || string.IsNullOrWhiteSpace(cache.LicenseKey))
        {
            SetTier(ServerTier.Free, "Free");
            return;
        }

        if (!CacheMatchesExpectedProduct(cache))
        {
            Console.WriteLine("[License] Cached license product/business mismatch; clearing.");
            ClearCache();
            SetTier(ServerTier.Free, "Free");
            return;
        }

        try
        {
            var valid = await ValidateAsync(cache.LicenseKey, cache.InstanceId);
            if (valid)
            {
                cache.Status = "active";
                cache.LastValidatedUtc = DateTime.UtcNow;
                SaveCache(cache);
                SetTier(ServerTier.Pro, "Pro (licensed)");
                return;
            }

            Console.WriteLine("[License] Cached license no longer valid. Reverting to Free.");
            ClearCache();
            SetTier(ServerTier.Free, "Free");
        }
        catch (Exception ex)
        {
            var age = DateTime.UtcNow - cache.LastValidatedUtc;
            if (age <= TimeSpan.FromDays(OfflineGraceDays))
            {
                SetTier(ServerTier.Pro, "Pro (offline, cached)");
                Console.WriteLine($"[License] Could not re-validate online ({ex.Message}); using cached Pro (grace).");
            }
            else
            {
                SetTier(ServerTier.Free, "Free (license needs re-validation online)");
                Console.WriteLine("[License] Offline beyond grace window; reverting to Free until re-validated.");
            }
        }
    }

    /// <summary>Activate a license key on this machine; on success unlock Pro and cache it.</summary>
    public static async Task<(bool ok, string message)> ActivateAsync(string licenseKey)
    {
        licenseKey = (licenseKey ?? "").Trim();
        if (string.IsNullOrWhiteSpace(licenseKey))
            return (false, "Enter a license key.");

        try
        {
            var existing = LoadCache();
            if (existing != null &&
                string.Equals(existing.LicenseKey, licenseKey, StringComparison.Ordinal) &&
                !string.IsNullOrWhiteSpace(existing.InstanceId) &&
                CacheMatchesExpectedProduct(existing))
            {
                try
                {
                    if (await ValidateAsync(licenseKey, existing.InstanceId))
                    {
                        existing.LastValidatedUtc = DateTime.UtcNow;
                        existing.Status = "active";
                        SaveCache(existing);
                        SetTier(ServerTier.Pro, "Pro (licensed)");
                        return (true, "Pro is already active on this PC.");
                    }
                }
                catch { /* retry activate below */ }
            }

            var (status, root, body) = await PostJsonAsync("/licenses/activate", new
            {
                license_key = licenseKey,
                name = BuildInstanceName(),
            });

            if (status == HttpStatusCode.OK || status == HttpStatusCode.Created)
            {
                string businessId = root.TryGetProperty("business_id", out var bid) ? (bid.GetString() ?? "") : "";
                string productId = "";
                if (root.TryGetProperty("product", out var product) && product.ValueKind == JsonValueKind.Object &&
                    product.TryGetProperty("product_id", out var pid))
                {
                    productId = pid.GetString() ?? "";
                }

                if (!string.Equals(businessId, ExpectedBusinessId, StringComparison.Ordinal) ||
                    !string.Equals(productId, ExpectedProductId, StringComparison.Ordinal))
                {
                    return (false, "That key is not a Griffin Stream Pro license.");
                }

                string instanceId = root.TryGetProperty("id", out var id) ? (id.GetString() ?? "") : "";
                if (string.IsNullOrWhiteSpace(instanceId))
                    return (false, "Activation succeeded but no seat id was returned. Try again or email " + SupportEmail + ".");

                var cache = new LicenseCache
                {
                    LicenseKey = licenseKey,
                    InstanceId = instanceId,
                    BusinessId = businessId,
                    ProductId = productId,
                    Status = "active",
                    ActivatedUtc = DateTime.UtcNow,
                    LastValidatedUtc = DateTime.UtcNow,
                };
                SaveCache(cache);
                SetTier(ServerTier.Pro, "Pro (licensed)");
                return (true, "Pro activated. Thank you!");
            }

            if ((int)status == 422)
            {
                return (false,
                    "This key is already active on the maximum number of PCs (3). " +
                    "Deactivate on another PC from its Griffin Stream server, or manage seats in your Dodo customer portal. " +
                    "Help: " + SupportEmail);
            }

            if (status == HttpStatusCode.NotFound)
                return (false, "License key not found. Check the key and try again.");

            if (status == HttpStatusCode.Forbidden)
                return (false, "That license key cannot be activated (inactive or revoked).");

            string err = ExtractErrorMessage(root, body);
            return (false, string.IsNullOrWhiteSpace(err)
                ? "That key could not be activated. Check the key and your internet connection."
                : err);
        }
        catch (Exception ex)
        {
            return (false, $"Activation failed: {ex.Message}");
        }
    }

    /// <summary>Release this PC's seat and revert to Free.</summary>
    public static async Task<(bool ok, string message)> DeactivateAsync()
    {
        var cache = LoadCache();
        if (cache == null || string.IsNullOrWhiteSpace(cache.LicenseKey) || string.IsNullOrWhiteSpace(cache.InstanceId))
        {
            ClearCache();
            SetTier(ServerTier.Free, "Free");
            return (true, "No active license on this PC.");
        }

        try
        {
            var (status, root, body) = await PostJsonAsync("/licenses/deactivate", new
            {
                license_key = cache.LicenseKey,
                license_key_instance_id = cache.InstanceId,
            });

            if (status == HttpStatusCode.OK || status == HttpStatusCode.NoContent)
            {
                ClearCache();
                SetTier(ServerTier.Free, "Free");
                return (true, "This PC was deactivated. You can activate on another PC.");
            }

            if (status == HttpStatusCode.NotFound || status == HttpStatusCode.Forbidden)
            {
                ClearCache();
                SetTier(ServerTier.Free, "Free");
                return (true, "License seat cleared on this PC.");
            }

            string err = ExtractErrorMessage(root, body);
            return (false, string.IsNullOrWhiteSpace(err)
                ? "Could not deactivate. Check your internet connection, then try again."
                : err);
        }
        catch (Exception ex)
        {
            return (false, $"Deactivation failed: {ex.Message}");
        }
    }

    private static async Task<bool> ValidateAsync(string licenseKey, string instanceId)
    {
        var payload = string.IsNullOrWhiteSpace(instanceId)
            ? (object)new { license_key = licenseKey }
            : new { license_key = licenseKey, license_key_instance_id = instanceId };

        var (status, root, _) = await PostJsonAsync("/licenses/validate", payload);
        if (status != HttpStatusCode.OK)
            throw new InvalidOperationException($"Validate HTTP {(int)status}");

        return root.TryGetProperty("valid", out var v) && v.ValueKind == JsonValueKind.True;
    }

    private static async Task<(HttpStatusCode status, JsonElement root, string body)> PostJsonAsync(string path, object payload)
    {
        var json = JsonSerializer.Serialize(payload);
        using var req = new HttpRequestMessage(HttpMethod.Post, ApiBase + path);
        req.Content = new StringContent(json, Encoding.UTF8, "application/json");
        req.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));

        using var resp = await Http.SendAsync(req);
        var body = await resp.Content.ReadAsStringAsync();

        JsonElement root;
        try
        {
            using var doc = JsonDocument.Parse(string.IsNullOrWhiteSpace(body) ? "{}" : body);
            root = doc.RootElement.Clone();
        }
        catch (JsonException)
        {
            root = default;
        }

        return (resp.StatusCode, root, body);
    }

    private static string ExtractErrorMessage(JsonElement root, string body)
    {
        if (root.ValueKind == JsonValueKind.Object)
        {
            foreach (var name in new[] { "message", "detail", "error", "code" })
            {
                if (root.TryGetProperty(name, out var p) && p.ValueKind == JsonValueKind.String)
                {
                    var s = p.GetString();
                    if (!string.IsNullOrWhiteSpace(s)) return s!;
                }
            }
        }

        if (!string.IsNullOrWhiteSpace(body) && body.Length < 200 && !body.TrimStart().StartsWith('{'))
            return body.Trim();
        return "";
    }

    private static bool CacheMatchesExpectedProduct(LicenseCache cache)
    {
        if (string.IsNullOrWhiteSpace(cache.BusinessId) || string.IsNullOrWhiteSpace(cache.ProductId))
            return false;
        return string.Equals(cache.BusinessId, ExpectedBusinessId, StringComparison.Ordinal) &&
               string.Equals(cache.ProductId, ExpectedProductId, StringComparison.Ordinal);
    }

    private static string BuildInstanceName()
    {
        var shortId = GetStableShortId();
        return $"{Environment.MachineName} ({shortId})";
    }

    private static string GetStableShortId()
    {
        try
        {
            using var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Cryptography");
            var guid = key?.GetValue("MachineGuid") as string;
            if (!string.IsNullOrWhiteSpace(guid))
            {
                var compact = guid.Replace("-", "", StringComparison.Ordinal);
                if (compact.Length >= 8)
                    return compact[^8..].ToLowerInvariant();
            }
        }
        catch { /* fall through */ }

        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(Environment.MachineName + "|" + Environment.UserName));
        return Convert.ToHexString(bytes.AsSpan(0, 4)).ToLowerInvariant();
    }

    private static void SetTier(ServerTier tier, string status)
    {
        bool changed;
        lock (_gate)
        {
            changed = CurrentTier != tier || StatusText != status;
            CurrentTier = tier;
            StatusText = status;
        }
        if (changed)
        {
            try { TierChanged?.Invoke(tier); } catch { /* subscribers are best-effort */ }
        }
    }

    private static LicenseCache? LoadCache()
    {
        try
        {
            if (!File.Exists(LicenseFile)) return null;
            return JsonSerializer.Deserialize<LicenseCache>(File.ReadAllText(LicenseFile), JsonOpts);
        }
        catch { return null; }
    }

    private static void SaveCache(LicenseCache cache)
    {
        try
        {
            Directory.CreateDirectory(LicenseDir);
            File.WriteAllText(LicenseFile, JsonSerializer.Serialize(cache));
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[License] Failed to save license cache: {ex.Message}");
        }
    }

    private static void ClearCache()
    {
        try { if (File.Exists(LicenseFile)) File.Delete(LicenseFile); } catch { /* ignore */ }
    }
}
