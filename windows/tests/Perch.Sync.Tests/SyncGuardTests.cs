using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class SyncGuardTests
{
    [Fact]
    public void NormalLaunchAllowsSync()
    {
        var env = new Dictionary<string, string?> { ["PATH"] = "/bin", ["APPDATA"] = @"C:\Users\p\AppData\Roaming" };
        Assert.True(SyncGuard.IsAllowed(env, new[] { "Perch.exe" }));
        Assert.True(SyncGuard.IsAllowed(env, new[] { "Perch.exe", "--show" }));
        Assert.True(SyncGuard.IsAllowed(env, new[] { "Perch.exe", "--link", "perch://keep-awake/on" }));
    }

    [Fact]
    public void AnyPerchEnvVarBlocksSyncCaseInsensitively()
    {
        var env = new Dictionary<string, string?> { ["perch_fake_keychron_os"] = "mac" };
        Assert.False(SyncGuard.IsAllowed(env, new[] { "Perch.exe" }));
    }

    [Fact]
    public void ExplicitRegistryDirReEnablesSync()
    {
        var env = new Dictionary<string, string?> { ["PERCH_REGISTRY_DIR"] = @"C:\tmp\reg", ["PERCH_SYNC_PASSWORD"] = "x" };
        Assert.True(SyncGuard.IsAllowed(env, new[] { "Perch.exe", "--config", "scratch.json" }));
    }

    [Theory]
    [InlineData("--config")]
    [InlineData("--config=a.json")]
    [InlineData("--config-file")]
    [InlineData("--config-file=a.json")]
    [InlineData("--selftest-ui")]
    [InlineData("--unknown-flag")]
    public void ScratchOrTestFlagsBlockSync(string flag)
    {
        var env = new Dictionary<string, string?>();
        Assert.False(SyncGuard.IsAllowed(env, new[] { "Perch.exe", flag, "val" }));
    }
}
