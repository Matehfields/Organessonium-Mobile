using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.IO;
using Organessonium.Services.MetadataEncryption;
using Organessonium.Services;

var options = new JsonSerializerOptions { PropertyNameCaseInsensitive = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
var master = Convert.FromHexString("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f");
var rows = JsonSerializer.Deserialize<List<InteropRow>>(File.ReadAllText(args[0]), options)!;
var output = new List<InteropRow>();
foreach (var row in rows)
{
    var codec = row.Bootstrap ? MetadataCodec.Standard() : new MetadataCodec(_ => master.ToArray(), () => row.Mode);
    var decoded = codec.Decode(row.Stored);
    if (!Encoding.UTF8.GetBytes(decoded).AsSpan().SequenceEqual(Encoding.UTF8.GetBytes(row.Plaintext)))
        throw new InvalidOperationException("Dart -> C# plaintext bytes mismatch.");
    output.Add(new(row.Mode, row.Plaintext, codec.Encode(row.Plaintext), row.Bootstrap));
}
File.WriteAllText(args[1], JsonSerializer.Serialize(output, options), new UTF8Encoding(false));
var salt = Enumerable.Range(0, 16).Select(i => (byte)i).ToArray();
const string password = " café 📷 ";
var derived = Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password), salt, 600000, HashAlgorithmName.SHA256, 32);
var header = "OEK1"u8.ToArray().Concat(new byte[] { 1, 32 }).Concat(master).ToArray();
var recovery = header.Concat(HMACSHA256.HashData(master, header)).ToArray();
File.WriteAllText(args[2], JsonSerializer.Serialize(new { password, salt = Convert.ToBase64String(salt),
    derivedKey = Convert.ToBase64String(derived), recovery = Convert.ToBase64String(recovery) }), new UTF8Encoding(false));
Console.WriteLine($"Dart -> C#: {rows.Count} authenticated plaintext byte comparisons passed. C# random envelopes written.");
record InteropRow(string Mode, string Plaintext, string Stored, bool Bootstrap = false);
