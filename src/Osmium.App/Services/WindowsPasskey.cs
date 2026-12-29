using System.Runtime.InteropServices;
using System.Text.Json;
using Osmium.Core.Services;

namespace Osmium.App.Services;

internal static partial class WindowsPasskey
{
    private const string RpId = "web.osmium.org.cn";
    private const string Origin = "https://" + RpId;
    private const string Library = "webauthn.dll";
    private const int RequireVerification = 1;

    [StructLayout(LayoutKind.Sequential)]
    private struct RelyingParty
    {
        internal int Version;
        internal nint Id, Name, Icon;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct User
    {
        internal int Version, Length;
        internal nint Id, Name, Icon, DisplayName;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ClientData
    {
        internal int Version, Length;
        internal nint Json, Hash;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Algorithm
    {
        internal int Version;
        internal nint Type;
        internal int Id;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Items
    {
        internal int Count;
        internal nint Pointer;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Credential
    {
        internal int Version, Length;
        internal nint Id, Type;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CreateOptions
    {
        internal int Version, Timeout;
        internal Items Exclude, Extensions;
        internal int Attachment, Resident, Verification, Attestation, Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GetOptions
    {
        internal int Version, Timeout;
        internal Items Allow, Extensions;
        internal int Attachment, Verification, Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Attestation
    {
        internal int Version;
        internal nint Format;
        internal int AuthLength;
        internal nint AuthData;
        internal int AttestationLength;
        internal nint AttestationData;
        internal int DecodeType;
        internal nint Decoded;
        internal int ObjectLength;
        internal nint ObjectData;
        internal int IdLength;
        internal nint Id;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Assertion
    {
        internal int Version, AuthLength;
        internal nint AuthData;
        internal int SignatureLength;
        internal nint Signature;
        internal Credential Credential;
        internal int UserLength;
        internal nint UserHandle;
    }

    [LibraryImport(Library)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial int WebAuthNAuthenticatorMakeCredential(nint owner, in RelyingParty rp, in User user,
        in Items parameters, in ClientData client, in CreateOptions options, out nint attestation);

    [LibraryImport(Library)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial int WebAuthNAuthenticatorGetAssertion(nint owner, nint rpId, in ClientData client,
        in GetOptions options, out nint assertion);

    [LibraryImport(Library)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial void WebAuthNFreeCredentialAttestation(nint result);

    [LibraryImport(Library)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial void WebAuthNFreeAssertion(nint result);

    private sealed class Arguments : IDisposable
    {
        private readonly List<nint> _allocations = [];

        private nint Track(nint pointer)
        {
            _allocations.Add(pointer);
            return pointer;
        }

        public nint String(string text) => Track(Marshal.StringToCoTaskMemUni(text));

        public nint Bytes(byte[] value)
        {
            var data = Track(Marshal.AllocCoTaskMem(value.Length));
            Marshal.Copy(value, 0, data, value.Length);
            return data;
        }

        public unsafe Items Array<T>(T[] items) where T : unmanaged
        {
            if (items.Length == 0) return default;
            var data = Track(Marshal.AllocCoTaskMem(checked(items.Length * sizeof(T))));
            items.AsSpan().CopyTo(new Span<T>((void*)data, items.Length));
            return new Items { Pointer = data, Count = items.Length };
        }

        public void Dispose()
        {
            foreach (var pointer in _allocations) Marshal.FreeCoTaskMem(pointer);
        }
    }

    private static byte[] Decode(string data, int max)
    {
        if (data.Length == 0 || data.Length > max * 2 || !data.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_'))
            throw new FormatException();
        var padded = data.Replace('-', '+').Replace('_', '/').PadRight((data.Length + 3) / 4 * 4, '=');
        var bytes = Convert.FromBase64String(padded);
        if (bytes.Length > max || Encode(bytes) != data) throw new FormatException();
        return bytes;
    }

    private static string Encode(byte[] bytes) =>
        Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    private static string Read(nint pointer, int length, int max)
    {
        if (pointer == 0 || length <= 0 || length > max) throw new FormatException();
        byte[] bytes = new byte[length];
        Marshal.Copy(pointer, bytes, 0, length);
        return Encode(bytes);
    }

    private static void Check(int status)
    {
        if (status == 0) return;
        if (status is unchecked((int)0x800704C7) or unchecked((int)0x80090036) or unchecked((int)0x80090011))
            throw new OperationCanceledException();
        Marshal.ThrowExceptionForHR(status);
        throw new InvalidOperationException();
    }

    public static Task<DeviceKeyProof> RequestAsync(nint parent, DeviceKeyChallenge challenge, bool create)
    {
        if (parent == 0 || challenge.Origin != Origin || challenge.RpId != RpId ||
            Decode(challenge.Challenge, 32).Length != 32 || challenge.Exclude.Length > 10)
            throw new InvalidOperationException();
        return Task.Run(() => Request(parent, challenge, create));
    }

    private static DeviceKeyProof Request(nint parent, DeviceKeyChallenge options, bool create)
    {
        using var args = new Arguments();
        var json = JsonSerializer.SerializeToUtf8Bytes(new
        {
            type = create ? "webauthn.create" : "webauthn.get",
            challenge = options.Challenge,
            origin = Origin,
            crossOrigin = false
        });
        var client = new ClientData { Version = 1, Json = args.Bytes(json), Length = json.Length, Hash = args.String("SHA-256") };
        var rp = args.String(RpId);
        if (!create)
        {
            var get = new GetOptions { Version = 1, Timeout = 100000, Verification = RequireVerification };
            Check(WebAuthNAuthenticatorGetAssertion(parent, rp, client, get, out var pointer));
            try
            {
                var result = Marshal.PtrToStructure<Assertion>(pointer);
                return new DeviceKeyProof
                {
                    ChallengeId = options.ChallengeId,
                    ClientData = Encode(json),
                    CredentialId = Read(result.Credential.Id, result.Credential.Length, 1023),
                    UserHandle = Read(result.UserHandle, result.UserLength, 64),
                    Signature = Read(result.Signature, result.SignatureLength, 512),
                    AuthenticatorData = Read(result.AuthData, result.AuthLength, 4096)
                };
            }
            finally { WebAuthNFreeAssertion(pointer); }
        }

        byte[] userId = Decode(options.UserHandle, 64);
        var relyingParty = new RelyingParty { Version = 1, Id = rp, Name = args.String("Osmium") };
        var display = args.String(options.UserName);
        var user = new User { Version = 1, Id = args.Bytes(userId), Length = userId.Length, Name = display, DisplayName = display };
        var type = args.String("public-key");
        var parameters = args.Array<Algorithm>([
            new Algorithm { Version = 1, Type = type, Id = -7 },
            new Algorithm { Version = 1, Type = type, Id = -257 }
        ]);
        var exclude = options.Exclude.Select(value =>
        {
            var id = Decode(value, 1023);
            return new Credential { Version = 1, Id = args.Bytes(id), Length = id.Length, Type = type };
        }).ToArray();
        var make = new CreateOptions
        {
            Version = 1, Timeout = 100000, Resident = 1, Verification = RequireVerification,
            Attestation = 1, Exclude = args.Array(exclude)
        };
        Check(WebAuthNAuthenticatorMakeCredential(parent, relyingParty, user, parameters, client, make, out var attestation));
        try
        {
            var result = Marshal.PtrToStructure<Attestation>(attestation);
            return new DeviceKeyProof
            {
                ChallengeId = options.ChallengeId,
                ClientData = Encode(json),
                CredentialId = Read(result.Id, result.IdLength, 1023),
                AuthenticatorData = Read(result.AuthData, result.AuthLength, 4096)
            };
        }
        finally { WebAuthNFreeCredentialAttestation(attestation); }
    }
}
