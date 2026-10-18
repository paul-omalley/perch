using Perch.Core.Config;
using Xunit;

namespace Perch.Core.Tests;

public class ResolutionTests
{
    private static ButtonBinding B(int bit, string kind, string? sys = null) =>
        new(Trigger.Button(bit), new ActionSpec(kind) { SystemAction = sys });

    private static AppConfig Sample()
    {
        var c = new AppConfig();
        c.Bindings.Add(B(3, ActionKinds.None));                                              // everything: button 4 does nothing
        c.SetOwnBindings(new[] { B(3, ActionKinds.System, "showDesktop"), B(4, ActionKinds.System, "lockScreen") },
                         new BindingScope(DeviceKinds.IstPro, null));
        c.SetOwnBindings(new[] { B(3, ActionKinds.Passthrough) }, new BindingScope(null, "chrome.exe"), "Chrome");
        c.SetOwnBindings(new[] { B(4, ActionKinds.System, "missionControl") }, new BindingScope(DeviceKinds.IstPro, "code.exe"), "VS Code");
        return c;
    }

    [Fact]
    public void ScopeChainIsMostSpecificFirst()
    {
        var chain = Sample().ScopeChain(new BindingScope(DeviceKinds.IstPro, "code.exe"));
        Assert.Equal(new[]
        {
            new BindingScope(DeviceKinds.IstPro, "code.exe"), new BindingScope(null, "code.exe"),
            new BindingScope(DeviceKinds.IstPro, null), BindingScope.Everything,
        }, chain);
    }

    [Fact]
    public void DeviceProfileBeatsEverything()
    {
        var r = Sample().Resolve(DeviceKinds.IstPro, null);
        Assert.Equal("showDesktop", r.ForButton(3)!.Action.SystemAction);
        Assert.Equal("lockScreen", r.ForButton(4)!.Action.SystemAction);
    }

    [Fact]
    public void OtherDevicesGetTheGlobalBinding()
    {
        var r = Sample().Resolve(null, null);
        Assert.Equal(ActionKinds.None, r.ForButton(3)!.Action.Kind);
        Assert.Null(r.ForButton(4));
    }

    [Fact]
    public void AppPassthroughCancelsMoreGeneralBindings()
    {
        // Chrome's passthrough on button 4 cancels the device's and the global binding, as on the Mac.
        // (The app chain is: app, then device, then everything; a passthrough applied last removes the trigger.)
        var c = Sample();
        var r = c.Resolve(DeviceKinds.IstPro, "chrome.exe");
        Assert.Null(r.ForButton(3));
        Assert.NotNull(r.ForButton(4));
    }

    [Fact]
    public void DeviceAndAppProfileIsMostSpecific()
    {
        var r = Sample().Resolve(DeviceKinds.IstPro, "code.exe");
        Assert.Equal("missionControl", r.ForButton(4)!.Action.SystemAction);
        Assert.Equal("showDesktop", r.ForButton(3)!.Action.SystemAction);
    }

    [Fact]
    public void InheritedAndSourceReportWhereABindingComesFrom()
    {
        var c = Sample();
        var scope = new BindingScope(DeviceKinds.IstPro, null);
        Assert.Equal(scope, c.BindingSource(Trigger.Button(3), scope));
        Assert.Equal(BindingScope.Everything, c.BindingSource(Trigger.Button(3), new BindingScope(DeviceKinds.Huge, null)));
        Assert.Equal(ActionKinds.None, c.InheritedBinding(Trigger.Button(3), scope)!.Action.Kind);
        Assert.Null(c.InheritedBinding(Trigger.Button(3), BindingScope.Everything));
        Assert.Null(c.EffectiveBinding(Trigger.Button(3), new BindingScope(null, "chrome.exe")));
    }

    [Fact]
    public void EmptyDeviceProfilesAreDroppedButAppProfilesStay()
    {
        var c = new AppConfig();
        c.SetOwnBindings(new[] { B(3, ActionKinds.None) }, new BindingScope(DeviceKinds.IstPro, null));
        c.SetOwnBindings(Array.Empty<ButtonBinding>(), new BindingScope(DeviceKinds.IstPro, null));
        Assert.Empty(c.Profiles);
        c.SetOwnBindings(Array.Empty<ButtonBinding>(), new BindingScope(null, "chrome.exe"), "Chrome");
        Assert.Single(c.Profiles);
    }

    [Fact]
    public void MacFileResolvesLikeTheMacForTheIstPro()
    {
        var c = ConfigStore.Decode(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fixtures", "mac-config.json")));
        var r = c.Resolve(DeviceKinds.IstPro, "chrome.exe");
        Assert.Equal("missionControl", r.ForButton(6)!.Action.SystemAction);
        Assert.Equal(ActionKinds.Effects, r.ForButton(5)!.Action.Kind);
        Assert.NotNull(r.ForWheel(WheelDirection.TiltRight));
    }
}
