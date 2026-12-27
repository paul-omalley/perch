using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class SwitchMemoryTests
{
    [Fact]
    public void SavesAndLoadsAndForgivesAMissingOrBadFile()
    {
        var path = Path.Combine(Path.GetTempPath(), $"perch-switches-{Guid.NewGuid():N}.json");
        try
        {
            Assert.Equal(new SwitchMemory(), SwitchMemory.Load(path));
            new SwitchMemory(HideDesktop: true).Save(path);
            Assert.Equal(new SwitchMemory(true, false), SwitchMemory.Load(path));
            File.WriteAllText(path, "not json");
            Assert.Equal(new SwitchMemory(), SwitchMemory.Load(path));
        }
        finally { File.Delete(path); }
    }
}
