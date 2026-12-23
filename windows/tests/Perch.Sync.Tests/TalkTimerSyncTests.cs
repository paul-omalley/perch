using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class TalkTimerSyncTests
{
    [Fact]
    public void TalkTimerIsNativeGlobalItemAndRoundTrips()
    {
        Assert.True(ConfigItems.IsNative("global/talkTimer"));

        var config = new AppConfig();
        PointerConfig.SetTalkTimer(config, new TalkTimerSettings
        {
            DurationMinutes = 45,
            HalfwayCue = false,
            WarningMinutes = new List<int> { 10, 5, 1 },
            HapticTarget = TalkTimerHapticTarget.Spotlight2,
            PillPosition = TalkTimerPosition.BottomLeft,
            SyncWithTeleprompter = true,
        });

        var items = ConfigItems.Items(config);
        Assert.True(items.ContainsKey("global/talkTimer"));

        var restored = new AppConfig();
        ConfigItems.Apply(items, restored);
        var loaded = PointerConfig.TalkTimer(restored);
        Assert.Equal(45, loaded.DurationMinutes);
        Assert.False(loaded.HalfwayCue);
        Assert.Equal(new[] { 10, 5, 1 }, loaded.WarningMinutes);
        Assert.Equal(TalkTimerHapticTarget.Spotlight2, loaded.HapticTarget);
        Assert.Equal(TalkTimerPosition.BottomLeft, loaded.PillPosition);
        Assert.True(loaded.SyncWithTeleprompter);
    }
}
