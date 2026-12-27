using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests;

public class SlideFollowTests
{
    private static readonly ScriptNavigation.Section[] Deck =
    {
        new("Slide 1", 1, 0), new("Slide 2", 1, 10), new("Slide 4: Demo", 1, 30),
    };

    [Fact]
    public void CountsSlidesEvenWithoutNotes()
    {
        Assert.Equal(1, SlideFollow.At(Deck, 0));
        Assert.Equal(2, SlideFollow.At(Deck, 25));
        Assert.Equal(3, SlideFollow.Step(Deck, 2, 1));
        Assert.Null(SlideFollow.Word(Deck, 3));
        Assert.Equal(30, SlideFollow.Word(Deck, SlideFollow.Step(Deck, 3, 1)));
        Assert.Equal(4, SlideFollow.Step(Deck, 4, 1));
        Assert.Equal(1, SlideFollow.Step(Deck, 1, -1));
        Assert.Null(SlideFollow.Number("Slides overview"));
    }

    [Theory]
    [InlineData("PAUSE", CueKind.Pause)]
    [InlineData("demo: open the app", CueKind.Demo)]
    [InlineData("Next Slide", CueKind.NextSlide)]
    [InlineData("demonstrate", null)]
    [InlineData("laughs", null)]
    public void NamesTheCues(string direction, CueKind? kind) => Assert.Equal(kind, Cues.Kind(direction));
}
