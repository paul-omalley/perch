using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class DesktopIconHiderTests
{
    private sealed class FakeShell : IDesktopIconShell
    {
        public long Layer = 42;
        public bool Visible = true;
        public int Calls;
        public long FindIconLayer() => Layer;
        public bool IsVisible(long layer) => Visible;
        public void SetVisible(long layer, bool visible) { Calls++; Visible = visible; }
    }

    private sealed class FakeMarker : IDesktopIconMarker
    {
        public bool Exists { get; set; }
        public void Write() => Exists = true;
        public void Clear() => Exists = false;
    }

    [Fact]
    public void HidingLeavesAMarkerAndHidesTheLayer()
    {
        var shell = new FakeShell(); var marker = new FakeMarker();
        var hider = new DesktopIconHider(shell, marker);
        Assert.True(hider.Hide());
        Assert.False(shell.Visible);
        Assert.True(marker.Exists);
        Assert.True(hider.IsHidden);
    }

    [Fact]
    public void ShowingPutsThemBackAndRemovesTheMarker()
    {
        var shell = new FakeShell(); var marker = new FakeMarker();
        var hider = new DesktopIconHider(shell, marker);
        hider.Hide();
        hider.Show();
        Assert.True(shell.Visible);
        Assert.False(marker.Exists);
        Assert.False(hider.IsHidden);
    }

    [Fact]
    public void NoIconLayerMeansNothingChangesAndNoMarker()
    {
        var shell = new FakeShell { Layer = 0 }; var marker = new FakeMarker();
        var hider = new DesktopIconHider(shell, marker);
        Assert.False(hider.Hide());
        Assert.False(marker.Exists);
        Assert.False(hider.IsHidden);
        Assert.Equal(0, shell.Calls);
    }

    [Fact]
    public void AMarkerFromAKilledRunIsRepairedAtStart()
    {
        var shell = new FakeShell { Visible = false }; var marker = new FakeMarker { Exists = true };
        var hider = new DesktopIconHider(shell, marker);
        Assert.True(hider.RecoverFromLastRun());
        Assert.True(shell.Visible);
        Assert.False(marker.Exists);
    }

    [Fact]
    public void NoMarkerMeansNothingIsTouchedAtStart()
    {
        var shell = new FakeShell(); var marker = new FakeMarker();
        Assert.False(new DesktopIconHider(shell, marker).RecoverFromLastRun());
        Assert.Equal(0, shell.Calls);
    }

    [Fact]
    public void ExplorerShowingTheLayerAgainIsHiddenAgainButOnlyWhileHidden()
    {
        var shell = new FakeShell(); var marker = new FakeMarker();
        var hider = new DesktopIconHider(shell, marker);
        Assert.False(hider.KeepHidden());                         // not hidden: leave Explorer alone
        hider.Hide();
        Assert.False(hider.KeepHidden());                         // still hidden: nothing to do
        shell.Visible = true; shell.Layer = 99;                   // Explorer restarted: a new, visible layer
        Assert.True(hider.KeepHidden());
        Assert.False(shell.Visible);
        hider.Show();
        shell.Visible = true;
        Assert.False(hider.KeepHidden());
    }
}
