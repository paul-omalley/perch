using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The copy-ready lines on the Automation page must be lines Perch really understands.</summary>
public class AutomationExamplesTests
{
    [Fact]
    public void ThePathIsQuotedOnlyWhenItNeedsToBe()
    {
        Assert.Equal("\"C:\\Users\\Paul O'Malley\\AppData\\Local\\Perch\\current\\cli\\perch.exe\" state",
            AutomationExamples.ToolLine(@"C:\Users\Paul O'Malley\AppData\Local\Perch\current\cli\perch.exe", "state"));
        Assert.Equal(@"C:\perch\perch.exe state", AutomationExamples.ToolLine(@"C:\perch\perch.exe", "state"));
        Assert.Equal("\"C:\\a b\\perch.exe\" %*", AutomationExamples.PassThroughLine(@"C:\a b\perch.exe"));
    }

    [Fact]
    public void EveryToolArgumentLineIsACommandPerchRuns()
    {
        foreach (var args in AutomationExamples.ToolArguments)
        {
            var words = args.Split(' ');
            if (words[0] is "state") continue;                       // a request, not a command
            var invocation = Automation.FromArguments(words);
            Assert.NotNull(invocation);
            Assert.NotNull(Automation.Info(invocation!.Command));
            Assert.Null(Automation.Problem(invocation));
        }
        Assert.Equal(4, AutomationExamples.ToolLines(@"C:\perch.exe").Count);
    }

    [Fact]
    public void EveryLinkIsASafeCommandALinkMayRun()
    {
        foreach (var link in AutomationExamples.Links)
        {
            var invocation = Automation.FromUrl(link);
            Assert.NotNull(invocation);
            Assert.Equal(AutomationSafety.Safe, Automation.SafetyOf(invocation!.Command));
            Assert.True(Automation.LinkMayRun(invocation, allowAny: false));
            Assert.Null(Automation.Problem(invocation));
        }
    }

    [Fact]
    public void ALinkIsWrittenFromACommandId()
    {
        Assert.Equal("perch://focus-dim/toggle", AutomationExamples.LinkFor("focus-dim.toggle"));
        Assert.Equal("Start-Process \"perch://focus-dim/toggle\"", AutomationExamples.PowerShellLink("perch://focus-dim/toggle"));
        foreach (var command in Automation.Commands.Where(c => c.Safety == AutomationSafety.Safe && c.Args.Count == 0))
            Assert.Equal(command.Id, Automation.FromUrl(AutomationExamples.LinkFor(command.Id))!.Command);
    }
}
