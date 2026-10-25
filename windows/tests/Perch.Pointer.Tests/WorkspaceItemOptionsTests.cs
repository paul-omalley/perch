using System.Text.Json;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The two per-app options of a workspace item that Windows can now set: only a window whose title contains some text, and minimise it after placing.</summary>
public class WorkspaceItemOptionsTests
{
    private static Workspace Sample() => new()
    {
        Id = "w", Name = "Work",
        Items =
        {
            new WorkspaceItem { Id = "a", AppName = "Chrome", Windows = new WindowsTarget { Exe = @"C:\Chrome\chrome.exe" }, Frame = new FrameFraction(0, 0, 0.5, 1) },
            new WorkspaceItem { Id = "b", AppName = "Notes", Windows = new WindowsTarget { Exe = @"C:\Notes\notes.exe" }, TitleContains = "Inbox" },
        },
    };

    [Fact]
    public void TheTitleRuleIsTrimmedAndKept()
    {
        var w = Sample();
        Assert.True(WorkspaceEdit.SetTitleContains(w, 0, "  Gmail "));
        Assert.Equal("Gmail", w.Items[0].TitleContains);
        Assert.Equal("Inbox", w.Items[1].TitleContains);              // the other item is not touched
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData(null)]
    public void ABlankTitleIsNoRuleAtAll(string? text)
    {
        var w = Sample();
        WorkspaceEdit.SetTitleContains(w, 1, text);
        Assert.Null(w.Items[1].TitleContains);
    }

    [Fact]
    public void AnItemThatIsNotThereChangesNothing()
    {
        var w = Sample();
        Assert.False(WorkspaceEdit.SetTitleContains(w, 5, "x"));
        Assert.False(WorkspaceEdit.SetTitleContains(w, -1, "x"));
        Assert.False(WorkspaceEdit.SetMinimised(w, 9, true));
    }

    [Fact]
    public void MinimiseAfterPlacingIsSetAndCleared()
    {
        var w = Sample();
        Assert.True(WorkspaceEdit.SetMinimised(w, 0, true));
        Assert.True(w.Items[0].Minimised);
        Assert.False(w.Items[1].Minimised);
        WorkspaceEdit.SetMinimised(w, 0, false);
        Assert.False(w.Items[0].Minimised);
    }

    [Fact]
    public void BothOptionsAreInTheFileWithTheMacsNames()
    {
        var w = Sample();
        WorkspaceEdit.SetTitleContains(w, 0, "Gmail");
        WorkspaceEdit.SetMinimised(w, 0, true);
        using var doc = JsonDocument.Parse(WorkspaceStore.ToJson(new[] { w }));
        var item = doc.RootElement[0].GetProperty("items")[0];
        Assert.Equal("Gmail", item.GetProperty("titleContains").GetString());
        Assert.True(item.GetProperty("minimised").GetBoolean());
    }

    [Fact]
    public void ATitleRuleDecidesWhichWindowIsTheItems()
    {
        var item = new WorkspaceItem { Windows = new WindowsTarget { Exe = @"C:\Chrome\chrome.exe" } };
        var inbox = new WindowFacts(1, "Inbox - Gmail", "Chrome_WidgetWin_1", @"C:\Chrome\chrome.exe", 10);
        var docs = new WindowFacts(2, "Docs", "Chrome_WidgetWin_1", @"C:\Chrome\chrome.exe", 10);
        Assert.True(WorkspaceMatch.Matches(item, inbox) && WorkspaceMatch.Matches(item, docs));
        WorkspaceEdit.SetTitleContains(new Workspace { Items = { item } }, 0, "gmail");
        Assert.True(WorkspaceMatch.Matches(item, inbox));
        Assert.False(WorkspaceMatch.Matches(item, docs));
    }
}
