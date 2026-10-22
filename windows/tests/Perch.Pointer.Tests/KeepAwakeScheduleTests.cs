using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class KeepAwakeScheduleTests
{
    /// <summary>Thursday 22 Oct 2026, 14:00.</summary>
    private static readonly DateTime Now = new(2026, 10, 22, 14, 0, 0);
    private static string Hm(DateTime? d) => d is { } x ? $"{x:HH:mm} d{x.Day}" : "nil";
    private static readonly string[] Weekdays = KeepAwakeSchedules.DayNames.Take(5).ToArray();

    [Fact]
    public void TypedTimes()
    {
        Assert.Equal("17:00 d22", Hm(KeepAwakeSchedules.ParseTime("5pm", Now)));
        Assert.Equal("17:30 d22", Hm(KeepAwakeSchedules.ParseTime("5:30 pm", Now)));
        Assert.Equal("17:30 d22", Hm(KeepAwakeSchedules.ParseTime("17:30", Now)));
        Assert.Equal("09:00 d23", Hm(KeepAwakeSchedules.ParseTime("9am", Now)));      // already past today: tomorrow
        Assert.Equal("00:00 d23", Hm(KeepAwakeSchedules.ParseTime("12am", Now)));
        Assert.Equal("17:00 d22", Hm(KeepAwakeSchedules.ParseTime("5", Now)));        // bare 12 hour: next 5 o'clock
        Assert.Equal("09:00 d23", Hm(KeepAwakeSchedules.ParseTime("09", Now)));       // leading zero means 24 hour
    }

    [Theory]
    [InlineData("")]
    [InlineData("soon")]
    [InlineData("25:00")]
    [InlineData("13pm")]
    [InlineData("5:99")]
    [InlineData("0pm")]
    public void NotATime(string bad) => Assert.Null(KeepAwakeSchedules.ParseTime(bad, Now));

    [Fact]
    public void TypedSchedules()
    {
        Assert.Equal(Weekdays, KeepAwakeSchedules.Parse("Monday to Friday from 09:00 to 17:00")!.Days);
        Assert.Equal("17:30", KeepAwakeSchedules.Parse("weekdays 9:00 to 17:30")!.To);
        Assert.Equal("09:00", KeepAwakeSchedules.Parse("weekdays 9:00 to 17:30")!.From);
        Assert.Equal(Weekdays, KeepAwakeSchedules.Parse("every day except Saturday and Sunday from 09:00 to 17:00")!.Days);
        Assert.Equal(new[] { "saturday", "sunday" }, KeepAwakeSchedules.Parse("weekends 10:00 to 12:00")!.Days);
        Assert.Equal(7, KeepAwakeSchedules.Parse("from 09:00 to 17:00")!.Days.Count);
        Assert.Equal(new[] { "monday", "wednesday" }, KeepAwakeSchedules.Parse("Monday, Wednesday 08:00 to 12:00")!.Days);
        Assert.Null(KeepAwakeSchedules.Parse("Monday 09:00"));                       // one time only
        Assert.Null(KeepAwakeSchedules.Parse("Monday 17:00 to 09:00"));              // ends before it starts
        Assert.Null(KeepAwakeSchedules.Parse("every day except from 09:00 to 17:00"));
    }

    [Fact]
    public void ActiveWindow()
    {
        var weekdays = new KeepAwakeSchedule(Weekdays, "09:00", "17:00");
        Assert.Equal("17:00 d22", Hm(KeepAwakeSchedules.ActiveWindowEnd(new[] { weekdays }, Now)));                  // Thursday 14:00
        Assert.Null(KeepAwakeSchedules.ActiveWindowEnd(new[] { weekdays }, new DateTime(2026, 10, 22, 8, 59, 0)));
        Assert.Null(KeepAwakeSchedules.ActiveWindowEnd(new[] { weekdays }, new DateTime(2026, 10, 22, 17, 0, 0)));   // the end is exclusive
        Assert.Null(KeepAwakeSchedules.ActiveWindowEnd(new[] { weekdays }, new DateTime(2026, 10, 24, 12, 0, 0)));   // Saturday
        var off = new KeepAwakeSchedule(Weekdays, "09:00", "17:00", enabled: false);
        Assert.Null(KeepAwakeSchedules.ActiveWindowEnd(new[] { off }, Now));
    }

    [Fact]
    public void Describing()
    {
        Assert.Equal("Every day", KeepAwakeSchedules.Describe(KeepAwakeSchedules.DayNames));
        Assert.Equal("Weekdays", KeepAwakeSchedules.Describe(Weekdays));
        Assert.Equal("Mon, Wed", KeepAwakeSchedules.Describe(new[] { "monday", "wednesday" }));
    }

    [Fact]
    public void StatusWords()
    {
        Assert.Equal("until 5:00 pm, 3h 0m left", KeepAwakeSchedules.UntilText(new DateTime(2026, 10, 22, 17, 0, 0), Now));
        Assert.Equal("tomorrow 9:00 am", KeepAwakeSchedules.EndsText(new DateTime(2026, 10, 23, 9, 0, 0), Now));
        Assert.Equal("Sat 9:00 am", KeepAwakeSchedules.EndsText(new DateTime(2026, 10, 24, 9, 0, 0), Now));
        Assert.Equal("45m", KeepAwakeSchedules.Left(2700));
        Assert.Equal("30s", KeepAwakeSchedules.Left(30));
    }

    [Fact]
    public void SettingsRoundTripAndTolerance()
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"keepAwake\":{\"startOnLaunch\":true,\"schedules\":[" +
            "{\"days\":[\"monday\"],\"from\":\"09:00\",\"to\":\"17:00\",\"enabled\":true},{\"days\":[\"noday\"],\"from\":\"09:00\",\"to\":\"17:00\"},{\"days\":5,\"from\":9}]}}");
        var k = PointerConfig.KeepAwake(c);
        Assert.True(k.StartOnLaunch);
        Assert.Equal(3, k.Schedules.Count);                 // read leniently...
        Assert.Single(k.Clamped().Schedules);               // ...and only the valid window survives
        PointerConfig.UpdateKeepAwake(c, x => x.Schedules = new List<KeepAwakeSchedule> { new(new[] { "tuesday" }, "08:00", "12:00") });
        var back = PointerConfig.KeepAwake(ConfigStore.Decode(ConfigStore.Encode(c)));
        Assert.Equal("tuesday", back.Schedules[0].Days[0]);
        Assert.Equal("12:00", back.Schedules[0].To);
        Assert.Contains("\"startOnLaunch\"", ConfigStore.Encode(c));

        var old = PointerConfig.KeepAwake(ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"keepAwake\":{\"stopOnLowBattery\":false}}"));
        Assert.Empty(old.Schedules); Assert.False(old.StartOnLaunch); Assert.False(old.StopOnLowBattery);
    }
}
