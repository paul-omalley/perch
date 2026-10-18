using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class DevicePlannerTests
{
    private static HidInterface Mouse(ushort vid, ushort pid, string? product = null, int? buttons = 5, string? maker = null) =>
        new(vid, pid, 1, 2, InputLength: 8, Product: product, Manufacturer: maker, MaxButtons: buttons, Path: $"{vid:x4}{pid:x4}m");

    private static HidInterface Other(ushort vid, ushort pid, ushort page, ushort usage) => new(vid, pid, page, usage, Path: $"{vid:x4}{pid:x4}{page:x}{usage}");

    private static ElecomCatalog Catalog() => ElecomCatalog.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "catalog.json")));

    private static IReadOnlyList<PlannedDevice> Plan(MouseRegistry? registry, out bool changed, params HidInterface[] hid) =>
        DevicePlanner.Plan(hid, registry ?? new MouseRegistry(), Catalog(), out changed);

    [Fact]
    public void TheDongleIsAnIstPro()
    {
        var d = Assert.Single(Plan(null, out _, Mouse(0x056E, 0x01A9, "ELECOM IST PRO"), Other(0x056E, 0x01A9, 0xFF00, 1)));
        Assert.Equal("istPro", d.Kind);
        Assert.Equal("IST Pro", d.Title);
        Assert.True(d.Connected);
        Assert.Equal(PlannedKind.IstPro, d.What);
        Assert.Equal("Bridge G1000 dongle", d.Subtitle);
    }

    [Fact]
    public void TheCableIsAnIstProToo()
    {
        var d = Assert.Single(Plan(null, out _, Mouse(0x056E, 0x018A)));
        Assert.Equal("istPro", d.Kind);
        Assert.Equal("Cable", d.Subtitle);
    }

    [Fact]
    public void TheDongleAndTheCableTogetherAreOneIstPro()
    {
        var d = Assert.Single(Plan(null, out _, Mouse(0x056E, 0x01A9), Mouse(0x056E, 0x018A)));
        Assert.Equal("Bridge G1000 dongle and cable", d.Subtitle);
    }

    [Theory]
    [InlineData((ushort)0x010C, "Wired")]
    [InlineData((ushort)0x010D, "Wireless dongle")]
    [InlineData((ushort)0x011C, "Wireless dongle")]
    [InlineData((ushort)0x019B, "Wired")]
    public void EveryHugeProductIdIsAHuge(ushort pid, string connection)
    {
        var d = Assert.Single(Plan(null, out _, Mouse(0x056E, pid)));
        Assert.Equal("huge", d.Kind);
        Assert.Equal("HUGE", d.Title);
        Assert.Equal(connection, d.Subtitle);
    }

    [Fact]
    public void ALogitechMouseIsLeftToTheLogitechFeature()
    {
        Assert.Empty(Plan(null, out _, Mouse(0x046D, 0xC08B, "G502")));
    }

    [Theory]
    [InlineData((ushort)0x4F57)]
    [InlineData((ushort)0x3434)]
    public void AKeyboardsMouseCollectionIsLeftToTheKeyboardsFeature(ushort vid)
    {
        Assert.Empty(Plan(null, out _, Mouse(vid, 0x0001, "Some Keyboard")));
    }

    [Fact]
    public void TheGloriousModelDIsListedByItsUsbId()
    {
        var registry = new MouseRegistry();
        var d = Assert.Single(Plan(registry, out var changed, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6, "SINO WEALTH"),
                                    Other(0x258A, 0x0033, 1, 6), Other(0x258A, 0x0033, 0xFF00, 1)));
        Assert.Equal("usb-258a-0033", d.Kind);
        Assert.Equal("Wired Gaming Mouse", d.Title);
        Assert.Equal(PlannedKind.OtherMouse, d.What);
        Assert.True(d.Connected);
        Assert.Equal("SINO WEALTH, USB 258A:0033", d.Subtitle);
        Assert.True(changed);
        Assert.Equal(6, registry.Get("usb-258a-0033")!.ButtonCount);
    }

    [Fact]
    public void TheKindMatchesTheCoreHelperTheRestOfTheAppUses()
    {
        Assert.Equal(Perch.Core.Config.DeviceKinds.FromUsb("258a", "0033"), DevicePlanner.UsbKind(0x258A, 0x0033));
    }

    [Fact]
    public void SeveralInterfacesOfOneMouseGiveOneEntry()
    {
        var hid = new[] { Mouse(0x1234, 0x0001, "Mouse", 3), Mouse(0x1234, 0x0001, "Mouse", 5) };
        Assert.Single(Plan(null, out _, hid));
    }

    [Fact]
    public void AMouseWithFewerThanTwoButtonsIsNotAMouseForPerch()
    {
        Assert.Empty(Plan(null, out _, Mouse(0x1234, 0x0001, "Pen", buttons: 1)));
        Assert.Single(Plan(null, out _, Mouse(0x1234, 0x0001, "Mystery", buttons: null)));
    }

    [Fact]
    public void ADeviceWithoutAMouseCollectionIsNotListed()
    {
        Assert.Empty(Plan(null, out _, Other(0x258A, 0x0033, 1, 6), Other(0x258A, 0x0033, 0xFF00, 1)));
    }

    [Fact]
    public void ANamelessMouseGetsItsUsbIdAsAName()
    {
        var d = Assert.Single(Plan(null, out _, Mouse(0x1234, 0xABCD, "  ")));
        Assert.Equal("Mouse 1234:ABCD", d.Title);
    }

    [Fact]
    public void AMouseSeenBeforeShowsAsNotConnectedWhenItIsGone()
    {
        var registry = new MouseRegistry();
        Plan(registry, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6));
        var d = Assert.Single(Plan(registry, out var changed));
        Assert.False(d.Connected);
        Assert.Equal("usb-258a-0033", d.Kind);
        Assert.Equal("Wired Gaming Mouse", d.Title);
        Assert.Equal("Seen before", d.Subtitle);
        Assert.False(changed);
    }

    [Fact]
    public void ARenameSticksWhileTheMouseIsPresent()
    {
        var registry = new MouseRegistry();
        Plan(registry, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6));
        registry.Get("usb-258a-0033")!.Name = "Glorious";
        var d = Assert.Single(Plan(registry, out var changed, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6)));
        Assert.Equal("Glorious", d.Title);
        Assert.False(changed);
    }

    [Fact]
    public void AHiddenMouseIsNotListedPresentOrNot()
    {
        var registry = new MouseRegistry();
        Plan(registry, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6));
        registry.Ignore("usb-258a-0033");
        Assert.Empty(Plan(registry, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6)));
        Assert.Empty(Plan(registry, out _));
        registry.Unignore("usb-258a-0033");
        Assert.Single(Plan(registry, out _));
    }

    [Fact]
    public void AnElecomMouseInTheCatalogueIsNamedFromIt()
    {
        var d = Assert.Single(Plan(null, out _, Mouse(0x056E, 0x013A, "ELECOM Wired Mouse", 5)));
        Assert.Equal("ELECOM M-XGx30UB", d.Title);
        Assert.Equal("Wired", d.Subtitle);
        Assert.NotNull(d.Catalogued);
        Assert.Contains("catalogue", d.Source);
    }

    [Fact]
    public void AnElecomMouseNotInTheCatalogueIsListedForTheModelPicker()
    {
        var registry = new MouseRegistry();
        var d = Assert.Single(Plan(registry, out _, Mouse(0x056E, 0x7777, "ELECOM Newfangled", 5)));
        Assert.Equal("ELECOM Newfangled", d.Title);
        Assert.Null(d.Catalogued);
        Assert.Equal("elecom", registry.Get("usb-056e-7777")!.Family);
    }

    [Fact]
    public void ChoosingAModelRenamesTheMouseAndTakesItsDetails()
    {
        var model = Catalog().ForPid(0x13A)!;
        var t = new MouseTraits { Name = "ELECOM Newfangled", VendorID = 0x056E, ProductID = 0x7777, Family = "elecom", ButtonCount = 3 };
        DevicePlanner.ApplyModel(t, model);
        Assert.Equal("ELECOM M-XGx30UB", t.Name);
        Assert.Equal(5, t.ButtonCount);
        Assert.Equal("elecom-M-XGM30UB_setting.png", t.Photo);
        Assert.Contains("chosen", t.Source);
    }

    [Fact]
    public void NothingPresentNothingListed()
    {
        Assert.Empty(Plan(null, out var changed));
        Assert.False(changed);
    }

    [Fact]
    public void ATouchpadOrPenIsNotAMouse()
    {
        Assert.Empty(Plan(null, out _, Mouse(0x06CB, 0xCD6E, "Touchpad", 2), Other(0x06CB, 0xCD6E, 0x0D, 5)));
        Assert.Empty(Plan(null, out _, Mouse(0x056A, 0x0357, "Wacom", 2), Other(0x056A, 0x0357, 0x0D, 2)));
    }

    [Fact]
    public void AGamepadOrAKeyboardWithMouseKeysIsNotAMouse()
    {
        Assert.Empty(Plan(null, out _, Mouse(0x28DE, 0x1102, "Steam Virtual", 3), Other(0x28DE, 0x1102, 1, 5)));
        Assert.Empty(Plan(null, out _, Mouse(0x1234, 0x0001, "Wireless Keyboard", 3), Other(0x1234, 0x0001, 1, 6)));
    }

    [Fact]
    public void AMouseThatAlsoShowsAKeyboardInterfaceIsKeptWhenItsNameSaysMouse()
    {
        // The Glorious Model D: keystroke-style buttons come from a keyboard interface.
        Assert.Single(Plan(null, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6), Other(0x258A, 0x0033, 1, 6)));
    }

    [Fact]
    public void ButtonsWithoutPointerMovementAreNotAMouse()
    {
        var noXy = new HidInterface(0x1234, 0x0001, 1, 2, MaxButtons: 3, HasXY: false);
        Assert.Empty(Plan(null, out _, noXy));
        var xy = new HidInterface(0x1234, 0x0001, 1, 2, MaxButtons: 3, HasXY: true);
        Assert.Single(Plan(null, out _, xy));
    }

    [Fact]
    public void ASkippedDeviceIsNotShownAsSeenBeforeWhilePluggedIn()
    {
        var registry = new MouseRegistry();
        registry.Register("usb-06cb-cd6e", new MouseTraits { Name = "Touchpad", VendorID = 0x06CB, ProductID = 0xCD6E });
        Assert.Empty(Plan(registry, out _, Mouse(0x06CB, 0xCD6E, "Touchpad", 2), Other(0x06CB, 0xCD6E, 0x0D, 5)));
    }

    private static HidInterface WithPath(ushort vid, ushort pid, string path, string? product = null) =>
        new(vid, pid, 1, 2, InputLength: 8, Product: product, MaxButtons: 5, Path: path);

    [Theory]
    [InlineData("ELECOM Virtual Mouse")]
    [InlineData("virtual mouse")]
    [InlineData("Hyper-V VIRTUAL Mouse")]
    public void AVirtualPointerIsNotListedByName(string product)
    {
        Assert.Empty(Plan(null, out _, Mouse(0x056E, 0x7777, product, 5)));
        Assert.Empty(Plan(null, out _, Mouse(0x1234, 0x0001, product, 5)));
    }

    [Theory]
    [InlineData(@"\\?\elecommousedevice#elcmoufilter#1&2&0&0#{d379b79f-4dd7-4c4a-b909-fc885d487438}")]
    [InlineData(@"\\?\hid#elcmouvirtual&col01#7&1&0&0000#{4d1e55b2-f16f-11cf-88cb-001111000030}")]
    public void AnElecomFilterOrVirtualPathIsNotListed(string path)
    {
        Assert.Empty(Plan(null, out _, WithPath(0x056E, 0x7777, path, "ELECOM Mouse")));
    }

    [Fact]
    public void AVirtualDeviceAnEarlierVersionRememberedIsForgottenAndNeverShownAsSeenBefore()
    {
        var registry = new MouseRegistry();
        registry.Register("usb-056e-7777", new MouseTraits { Name = "ELECOM Virtual Mouse", VendorID = 0x056E, ProductID = 0x7777, Family = "elecom" });
        registry.Register("usb-1234-0002", new MouseTraits { Name = "Virtual Thing", VendorID = 0x1234, ProductID = 2 });
        Assert.Empty(Plan(registry, out var changed));
        Assert.True(changed);
        Assert.Empty(registry.Order);
        Assert.Empty(Plan(registry, out _, Mouse(0x056E, 0x7777, "ELECOM Virtual Mouse", 5)));
    }

    [Fact]
    public void RealElecomMiceStillShowWhateverTheirStringsSay()
    {
        // The IST Pro and HUGE, and catalogue mice, are never taken for virtual.
        Assert.Single(Plan(null, out _, WithPath(0x056E, 0x01A9, @"\\?\elecommousedevice#x", "ELECOM Virtual Mouse")));
        Assert.Single(Plan(null, out _, WithPath(0x056E, 0x010C, @"\\?\hid#elcmou", "HUGE")));
        var d = Assert.Single(Plan(null, out _, WithPath(0x056E, 0x013A, @"\\?\hid#elcmou", "ELECOM Wired Mouse")));
        Assert.Equal("ELECOM M-XGx30UB", d.Title);
    }

    [Fact]
    public void AHiddenDeviceStaysHiddenAcrossARestart()
    {
        var registry = new MouseRegistry();
        Plan(registry, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6));
        registry.Ignore("usb-258a-0033");
        var reloaded = MouseRegistry.Load(registry.ToJson());
        Assert.True(reloaded.IsIgnored("usb-258a-0033"));
        Assert.Empty(Plan(reloaded, out _, Mouse(0x258A, 0x0033, "Wired Gaming Mouse", 6)));
    }
}
