using Perch.Core;
using Xunit;

namespace Perch.Core.Tests;

public class StartupEntryTests
{
    [Fact]
    public void Reads_the_program_from_the_command()
    {
        Assert.Equal(@"C:\A B\Perch.exe", StartupEntry.ExePath("\"C:\\A B\\Perch.exe\" --x"));
        Assert.Equal(@"C:\A B\Perch.exe", StartupEntry.ExePath(@"C:\A B\Perch.exe --x"));
        Assert.Null(StartupEntry.ExePath(""));
    }

    [Fact]
    public void Starts_only_when_the_program_is_there_and_Windows_has_not_switched_it_off()
    {
        const string command = "\"C:\\Perch.exe\"";
        Assert.True(StartupEntry.WillStart(command, null, _ => true));
        Assert.True(StartupEntry.WillStart(command, new byte[] { 2, 0 }, _ => true));
        Assert.False(StartupEntry.WillStart(command, new byte[] { 1, 0 }, _ => true));
        Assert.False(StartupEntry.WillStart(command, new byte[] { 3, 0 }, _ => true));
        Assert.False(StartupEntry.WillStart(command, null, _ => false));
        Assert.False(StartupEntry.WillStart(null, null, _ => true));
    }
}
