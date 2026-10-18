using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class IstProStatusTests
{
    private static readonly int[] Stages = { 500, 1100, 1500 };
    private static (string, CpiWriteOutcome) Ok(string route = "dongle", int attempts = 1) => (route, new CpiWriteOutcome(true, attempts, null, Stages, "x"));
    private static (string, CpiWriteOutcome) Bad(string route = "dongle") => (route, new CpiWriteOutcome(false, 2, "the mouse did not answer message 1 of 4", Stages, "x"));
    private static string Time(DateTime t) => "10:42";

    [Fact]
    public void MouseAssistantRunningMeansNothingIsWrittenAndSaysSo()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { MouseAssistantRunning = true, Routes = new[] { "dongle" }, NotSent = true });
        Assert.Contains("Mouse Assistant is running", text);
        Assert.Contains("not sent", text);
        Assert.Equal(NoteTone.Warning, tone);
    }

    [Fact]
    public void AMouseThatIsNotThereIsNotClaimedAsSent()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { NotSent = true });
        Assert.Contains("not sent", text);
        Assert.Contains("not reachable", text);
        Assert.Equal(NoteTone.Warning, tone);
    }

    [Fact]
    public void ReachableButUntouchedSaysNothingIsWrittenUntilYouChangeAStage()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { Routes = new[] { "dongle", "cable" } });
        Assert.Contains("dongle and cable", text);
        Assert.Contains("Nothing is written until you change a stage", text);
        Assert.Equal(NoteTone.Neutral, tone);
    }

    [Fact]
    public void AConfirmedSendSaysWhatTheMouseAcknowledged()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { Routes = new[] { "dongle" }, Chosen = Stages, Last = new[] { Ok() }, LastAt = DateTime.Now }, Time);
        Assert.Contains("500 / 1100 / 1500 CPI at 10:42", text);
        Assert.Contains("acknowledged every message", text);
        Assert.Equal(NoteTone.Good, tone);
    }

    [Fact]
    public void ASecondTryIsMentioned()
    {
        var (text, _) = IstProStatus.Describe(new CpiState { Routes = new[] { "dongle" }, Chosen = Stages, Last = new[] { Ok(attempts: 2) } }, Time);
        Assert.Contains("second try", text);
    }

    [Fact]
    public void ANotConfirmedSendIsNeverDressedUpAsASuccess()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { Routes = new[] { "dongle" }, Chosen = Stages, Last = new[] { Bad() }, LastAt = DateTime.Now }, Time);
        Assert.StartsWith("Not confirmed", text);
        Assert.Contains("did not answer", text);
        Assert.Contains("may still have its old stages", text);
        Assert.Equal(NoteTone.Warning, tone);
    }

    [Fact]
    public void OneRouteConfirmedAndOneNotIsReportedAsBoth()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { Routes = new[] { "dongle", "cable" }, Chosen = Stages, Last = new[] { Ok("cable"), Bad("dongle") } }, Time);
        Assert.Contains("acknowledged", text);
        Assert.Contains("Not confirmed by the dongle", text);
        Assert.Equal(NoteTone.Warning, tone);
    }

    [Fact]
    public void StagesChangedSinceTheLastConfirmedSendAreFlagged()
    {
        var (text, tone) = IstProStatus.Describe(new CpiState { Routes = new[] { "dongle" }, Chosen = new[] { 600, 1100, 1500 }, Last = new[] { Ok() } }, Time);
        Assert.Contains("press Send to the mouse", text);
        Assert.Equal(NoteTone.Warning, tone);
    }

    [Fact]
    public void WhileWritingItSaysSending()
    {
        Assert.Contains("Sending", IstProStatus.Describe(new CpiState { Writing = true }).Text);
    }
}
