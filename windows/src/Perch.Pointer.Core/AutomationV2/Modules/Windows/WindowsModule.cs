using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Actions, displays and windows (contract section 15; a port of the Mac's WindowsModule.swift). The routes and every rule are pure; the platform host
/// (<see cref="IWindowsAreaHost"/>) does the system calls. With no host the module is a stub that reports <c>available: false</c>, which is what the default
/// conformance fixture and a build with no window support get. A host is given to the constructor (tests), found as <c>Host.Service&lt;IWindowsAreaHost&gt;()</c>,
/// or set once as <see cref="Default"/> by the Windows app (the capability checks have no request to read a service from).
/// </summary>
public sealed class WindowsModule : IAutomationModule
{
    private readonly IWindowsAreaHost? given;
    /// <summary>The app's own host, set once when the app starts. A host given to the constructor wins.</summary>
    public static IWindowsAreaHost? Default { get; set; }

    public WindowsModule() { }
    public WindowsModule(IWindowsAreaHost host) { given = host; }

    public string Id => "windows";
    private IWindowsAreaHost? Current => given ?? Default;

    public void Register(ModuleBuilder b)
    {
        b.Area(() => Current == null ? new Capability(false, "The windows area is not built yet.") : new Capability(true));
        b.Feature("windowTargeting", () => Current == null ? new Capability(false, "Acting on a chosen window arrives with the windows area.") : new Capability(true));
        b.Feature("alwaysOnTop", () => new Capability(true, null, Current?.PinMode ?? "topmost"));
        b.Feature("events.displayChanged", () => Current == null ? new Capability(false, "Display change events arrive with the windows area.") : new Capability(true));
        b.Feature("elevatedWindowMove", () => new Capability(Current?.ElevatedWindowMove ?? false, Current?.ElevatedWindowMove == true ? null : "An elevated window cannot be moved unless Perch is elevated too."));
        b.EventType("display.changed");
        var routes = new WindowsRoutes(this);
        routes.Register(b);
    }

    internal IWindowsAreaHost? HostFor(RouteContext ctx) => given ?? ctx.Host.Service<IWindowsAreaHost>() ?? Default;

    /// <summary>The <c>display.changed</c> event data: how many displays there are now, and each one (no windows, no titles).</summary>
    public static JsonObject DisplayChangedData(IEnumerable<DisplayRecord> displays)
    {
        var numbered = DisplayCatalog.Number(displays);
        return new JsonObject { ["count"] = numbered.Count, ["displays"] = new JsonArray(numbered.Select(n => (JsonNode?)WindowsRoutes.DisplayBasics(n)).ToArray()) };
    }
}

internal sealed class WindowsRoutes
{
    private readonly WindowsModule module;
    public WindowsRoutes(WindowsModule module) { this.module = module; }

    private sealed record Desktop(List<NumberedDisplay> Displays, IReadOnlyList<WindowRecord> Windows, string? FrontId, HashSet<string> Pinned);

    public void Register(ModuleBuilder b)
    {
        var place = new[] { "target", "layout", "frame", "x", "y", "w", "h", "toDisplay", "dryRun" };
        b.Get("/v2/actions", ctx => ActionList(ctx), "List the actions");
        b.Get("/v2/actions/{id}", ctx => ActionShow(ctx), "Describe an action");
        b.Post("/v2/actions/{id}/check", Tier.Safe, ActionCheck, "Whether an action can run now", body: new[] { "target" });
        b.Post("/v2/actions/{id}/run", Tier.Guarded, ActionRun, "Run an action, on a window if it takes one", body: new[] { "target", "dryRun" }, dryRun: true);
        b.Get("/v2/displays", ctx => DisplayList(ctx), "List the displays");
        b.Get("/v2/displays/{ref}", ctx => DisplayShow(ctx), "Show a display");
        b.Get("/v2/windows", ctx => WindowList(ctx), "List the windows");
        b.Get("/v2/windows:pinned", ctx => WindowPinned(ctx), "List the pinned windows");
        b.Get("/v2/windows/{id}", ctx => WindowShow(ctx), "Show a window");
        b.Get("/v2/layouts", ctx => LayoutList(ctx), "List the named layouts");
        b.Post("/v2/windows:place", Tier.Guarded, ctx => WindowPlace(ctx, null), "Place a window", body: place, dryRun: true);
        b.Post("/v2/windows:focus", Tier.Guarded, ctx => WindowFocus(ctx, null), "Focus a window", body: new[] { "target" });
        b.Post("/v2/windows:pin", Tier.Safe, ctx => WindowPin(ctx, null, true), "Pin a window", body: new[] { "target" });
        b.Post("/v2/windows:unpin", Tier.Safe, ctx => WindowPin(ctx, null, false), "Unpin a window", body: new[] { "target" });
        b.Post("/v2/windows/{id}/place", Tier.Guarded, ctx => WindowPlace(ctx, ctx.Param("id")), "Place a window", body: place, dryRun: true);
        b.Post("/v2/windows/{id}/focus", Tier.Guarded, ctx => WindowFocus(ctx, ctx.Param("id")), "Focus a window", body: Array.Empty<string>());
        b.Post("/v2/windows/{id}/pin", Tier.Safe, ctx => WindowPin(ctx, ctx.Param("id"), true), "Pin a window", body: Array.Empty<string>());
        b.Post("/v2/windows/{id}/unpin", Tier.Safe, ctx => WindowPin(ctx, ctx.Param("id"), false), "Unpin a window", body: Array.Empty<string>());
    }

    // ---- views of the desktop

    private IWindowsAreaHost Host(RouteContext ctx) =>
        module.HostFor(ctx) ?? throw Failure.Unsupported("windows", ctx.Host.Platform, "The windows area is not built in this version.").Throw();

    private static Desktop Look(IWindowsAreaHost h, bool all = true) =>
        new(DisplayCatalog.Number(h.Displays()), h.Windows(all), h.FrontWindowId(), new HashSet<string>(h.PinnedWindowIds()));

    private static string Who(WindowRecord w) => $"{w.AppName} ({w.Id})";

    private static JsonObject WindowJson(IWindowsAreaHost host, WindowRecord w, Desktop d, bool verbose = false)
    {
        var app = new JsonObject { ["name"] = w.AppName, ["pid"] = w.Pid };
        if (w.BundleId != null) app["bundleId"] = w.BundleId;
        if (w.Exe != null) app["exe"] = w.Exe;
        var o = new JsonObject
        {
            ["id"] = w.Id, ["app"] = app, ["title"] = host.TitlesAvailable ? w.Title : "", ["frame"] = w.Frame.ToJson(),
            ["display"] = DisplayCatalog.Holding(w.Frame, d.Displays)?.Id ?? "",
            ["minimised"] = w.Minimised, ["fullscreen"] = w.Fullscreen, ["frontmost"] = w.Id == d.FrontId, ["pinned"] = d.Pinned.Contains(w.Id),
            ["canMove"] = w.CanMove, ["canResize"] = w.CanResize,
        };
        if (w.Elevated is { } e) o["elevated"] = e;
        if (verbose) { o["layer"] = w.Layer; o["standard"] = w.Ordinary; }
        return o;
    }

    internal static JsonObject DisplayBasics(NumberedDisplay n)
    {
        var r = n.Record;
        return new JsonObject
        {
            ["id"] = r.Id, ["index"] = n.Index, ["name"] = r.Name, ["main"] = r.Main, ["scale"] = r.Scale,
            ["frame"] = r.Frame.ToJson(), ["usable"] = r.Usable.ToJson(), ["pixels"] = new JsonObject { ["w"] = r.PixelsWide, ["h"] = r.PixelsHigh },
        };
    }

    private static JsonObject DisplayJson(NumberedDisplay n, Desktop d)
    {
        var o = DisplayBasics(n);
        o["windows"] = new JsonArray(d.Windows.Where(w => w.Ordinary && !w.Minimised && DisplayCatalog.Holding(w.Frame, d.Displays)?.Id == n.Id).Select(w => (JsonNode?)JsonValue.Create(w.Id)).ToArray());
        return o;
    }

    private static int? QueryInt(RouteContext ctx, string name) => ctx.Q(name) is { } s && int.TryParse(s, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) ? n : null;

    /// <summary><c>{items, next?}</c> for a list, with <c>limit</c> and <c>cursor</c> (an offset) from the query.</summary>
    private static RouteResult Page(RouteContext ctx, IReadOnlyList<JsonNode?> items, IEnumerable<string>? warnings = null)
    {
        var limit = Math.Min(Math.Max(QueryInt(ctx, "limit") ?? 200, 1), 1000);
        var start = Math.Max(QueryInt(ctx, "cursor") ?? 0, 0);
        var slice = items.Skip(start).Take(limit).ToList();
        var data = new JsonObject { ["items"] = new JsonArray(slice.ToArray()) };
        if (start + slice.Count < items.Count) data["next"] = (start + slice.Count).ToString(CultureInfo.InvariantCulture);
        if (warnings != null) ctx.Warnings.AddRange(warnings);
        return RouteResult.Ok(data);
    }

    private static string? Permission(RouteContext ctx, string name) => ctx.Host.Facts().Permissions is { } p && p.TryGetValue(name, out var v) ? v : null;

    private static void RequireAccessibility(RouteContext ctx)
    {
        if (Permission(ctx, "accessibility") == "denied")
            throw new Failure(ErrorCode.PermissionDenied, "Perch cannot move windows without Accessibility permission.",
                new JsonObject { ["permission"] = "accessibility", ["pane"] = "macos:Privacy_Accessibility" }, "Allow Perch in Privacy and Security, Accessibility.").Throw();
    }

    private static Failure CannotMove(WindowRecord w) =>
        new(ErrorCode.PermissionDenied, "Perch cannot move that window.", new JsonObject { ["permission"] = w.Elevated == true ? "unelevated-window" : "accessibility" },
            w.Elevated == true ? "It is an elevated window. Run Perch as administrator to move it." : "That window does not allow it.");

    private static async Task<bool> IsPausedAsync(RouteContext ctx)
    {
        try { return (await ctx.Host.SnapshotAsync().ConfigureAwait(false)).Paused; }
        catch (Exception) { return false; }
    }

    // ---- displays

    private RouteResult DisplayList(RouteContext ctx)
    {
        var h = Host(ctx); var d = Look(h);
        return Page(ctx, d.Displays.Select(n => (JsonNode?)DisplayJson(n, d)).ToList());
    }

    private RouteResult DisplayShow(RouteContext ctx)
    {
        var h = Host(ctx); var d = Look(h);
        var (n, how) = DisplayCatalog.Resolve(ctx.Param("ref"), d.Displays, ctx.Fuzzy, ctx.Exact);
        ctx.Matched = how;
        return RouteResult.Ok(DisplayJson(n, d));
    }

    // ---- windows

    private RouteResult WindowList(RouteContext ctx)
    {
        var h = Host(ctx);
        var all = ctx.QBool("all");
        var d = Look(h, all);
        var list = (all ? d.Windows : d.Windows.Where(w => w.Ordinary)).ToList();
        if (ctx.Q("app") is { } app)
        {
            var apps = new Dictionary<string, WindowRecord>();
            foreach (var w in list) apps.TryAdd(w.AppKey, w);
            var m = Ref.Resolve(apps.Values.ToList(), app, "app", w => w.AppKey, w => w.AppName, ctx.Fuzzy, ctx.Exact);
            list = list.Where(w => w.AppKey == m.Item.AppKey).ToList();
        }
        if (ctx.Q("display") is { } display)
        {
            var (n, _) = DisplayCatalog.Resolve(display, d.Displays, ctx.Fuzzy, ctx.Exact);
            list = list.Where(w => DisplayCatalog.Holding(w.Frame, d.Displays)?.Id == n.Id).ToList();
        }
        if (ctx.Q("title") is { } title) { var needle = title.Trim(); list = list.Where(w => w.Title.Trim().Contains(needle, StringComparison.OrdinalIgnoreCase)).ToList(); }
        var warnings = h.TitlesAvailable ? null : new[] { "Window titles are empty: Perch needs Screen Recording permission to read them." };
        return Page(ctx, list.Select(w => (JsonNode?)WindowJson(h, w, d, all)).ToList(), warnings);
    }

    private RouteResult WindowShow(RouteContext ctx)
    {
        var h = Host(ctx);
        var reference = ctx.Param("id");
        var id = WindowIds.Normalise(reference) ?? throw Failure.Invalid("A window is given by its id, such as w4182.", "bad-window-id", member: "id", hint: "perch window list shows the ids.").Throw();
        var d = Look(h);
        var w = d.Windows.FirstOrDefault(x => x.Id == id)
            ?? throw new Failure(ErrorCode.NotFound, $"There is no window {id}.", new JsonObject { ["kind"] = "window", ["ref"] = reference }, "Window ids last only while the window exists.").Throw();
        ctx.Matched = "id";
        return RouteResult.Ok(WindowJson(h, w, d, true));
    }

    private RouteResult WindowPinned(RouteContext ctx)
    {
        var h = Host(ctx); var d = Look(h);
        var items = h.PinnedWindowIds().Select(id => d.Windows.FirstOrDefault(w => w.Id == id)).Where(w => w != null).Select(w => (JsonNode?)WindowJson(h, w!, d)).ToArray();
        return RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(items), ["mode"] = h.PinMode });
    }

    // ---- layouts

    private RouteResult LayoutList(RouteContext ctx)
    {
        var h = Host(ctx); var d = Look(h);
        var (chosen, _) = DisplayCatalog.Resolve(ctx.Q("display") ?? "main", d.Displays, ctx.Fuzzy, ctx.Exact);
        WRect? current = null;
        if (ctx.Q("window") is { } reference)
        {
            var id = WindowIds.Normalise(reference);
            var w = id == null ? null : d.Windows.FirstOrDefault(x => x.Id == id);
            if (w == null) throw Failure.NotFound("window", reference).Throw();
            current = w.Frame;
        }
        var items = new JsonArray();
        foreach (var name in LayoutNames.All)
        {
            var o = new JsonObject { ["id"] = name, ["name"] = LayoutNames.Kebab(name), ["relative"] = LayoutNames.Relative.Contains(name) };
            if (LayoutNames.ActionFor(name) is { } action)
            {
                o["action"] = action;
                o["title"] = Perch.Core.Catalog.ActionCatalog.Entry(action)?.Title ?? action;
            }
            var needsWindow = LayoutNames.Relative.Contains(name);
            WRect? rect = !needsWindow || current != null ? LayoutMath.Target(name, chosen.Record.Usable, current ?? chosen.Record.Usable) : null;
            o["rect"] = rect?.ToJson();
            items.Add(o);
        }
        return RouteResult.Ok(new JsonObject { ["display"] = chosen.Id, ["items"] = items });
    }

    // ---- actions

    private static (ActionInfo Info, string How) FindAction(RouteContext ctx, string reference)
    {
        var all = ActionTable.All();
        var m = Ref.Resolve(all, reference, "action", a => a.Id, a => a.Title, ctx.Fuzzy, ctx.Exact);
        return (m.Item, m.HowName);
    }

    private RouteResult ActionList(RouteContext ctx)
    {
        var list = ActionTable.All();
        if (ctx.Q("category") is { } c)
        {
            if (!ActionTable.CategoryNames.Contains(c.ToLowerInvariant()))
                throw Failure.Validation($"Unknown category \"{c}\".", Failure.Problem("category", "not-allowed", "Not a category.", new JsonArray(ActionTable.CategoryNames.Select(n => (JsonNode?)JsonValue.Create(n)).ToArray()))).Throw();
            list = list.Where(a => a.Category == c.ToLowerInvariant()).ToList();
        }
        if (ctx.Q("platform") is { } p)
        {
            if (p.ToLowerInvariant() is not ("mac" or "windows"))
                throw Failure.Validation($"Unknown platform \"{p}\".", Failure.Problem("platform", "not-allowed", "mac or windows.", new JsonArray("mac", "windows"))).Throw();
            list = list.Where(a => a.Available(p.ToLowerInvariant())).ToList();
        }
        if (ctx.Q("targetable") is { } t) { var want = Automation.ParseBool(t) ?? true; list = list.Where(a => a.Targetable == want).ToList(); }
        if (ctx.Q("runnable") is { } r) { var want = Automation.ParseBool(r) ?? true; list = list.Where(a => a.Runnable == want).ToList(); }
        if (ctx.Q("q") is { } q)
        {
            var needle = q.Trim();
            list = list.Where(a => a.Id.Contains(needle, StringComparison.OrdinalIgnoreCase) || a.Title.Contains(needle, StringComparison.OrdinalIgnoreCase)).ToList();
        }
        return Page(ctx, list.Select(a => (JsonNode?)a.ToJson()).ToList());
    }

    private RouteResult ActionShow(RouteContext ctx)
    {
        var (info, how) = FindAction(ctx, ctx.Param("id"));
        ctx.Matched = how;
        return RouteResult.Ok(info.ToJson());
    }

    private static string NotRunnableMessage(ActionInfo info) => (info.NotRunnableReason ?? "") switch
    {
        "needs-held-button" => $"{info.Title} needs a button to hold or toggle it, so it cannot run on its own.",
        "use-macro-run" => "Run a macro with macro run.",
        _ => $"{info.Title} needs a parameter, so it cannot run on its own.",
    };

    private static Failure NotRunnable(ActionInfo info) =>
        new(ErrorCode.InvalidArgument, NotRunnableMessage(info),
            new JsonObject { ["reason"] = "not-runnable", ["notRunnableReason"] = info.NotRunnableReason ?? "needs-parameter", ["member"] = "id" },
            info.NotRunnableReason == "use-macro-run" ? "perch macro run <name>" : "Bind it to a button in Perch.");

    private static Failure NotTargetable(ActionInfo info) =>
        Failure.Invalid($"{info.Title} does not take a window target.", "not-targetable", member: "target", hint: "Targets work on window actions: perch action list --targetable.");

    private async Task<RouteResult> ActionCheck(RouteContext ctx)
    {
        var h = Host(ctx);
        var (info, how) = FindAction(ctx, ctx.Param("id"));
        ctx.Matched = how;
        var target = TargetSpec.Parse(ctx.Body, ctx.Request.Query);
        if (!target.IsEmpty && !info.Targetable) throw NotTargetable(info).Throw();
        var reasons = new JsonArray();
        JsonObject Reason(string code, string message, params (string, JsonNode?)[] extra)
        {
            var o = new JsonObject { ["code"] = code, ["message"] = message };
            foreach (var (k, v) in extra) o[k] = v;
            return o;
        }
        if (!info.Available(ctx.Host.Platform)) reasons.Add(Reason("not-on-this-platform", info.WindowsReason ?? "This action is not available on this platform."));
        if (!info.Runnable) reasons.Add(Reason("not-runnable", NotRunnableMessage(info), ("reason", info.NotRunnableReason ?? "needs-parameter")));
        if (await IsPausedAsync(ctx).ConfigureAwait(false)) reasons.Add(Reason("paused", "Perch is paused."));
        if (info.Targetable)
        {
            if (Permission(ctx, "accessibility") == "denied") reasons.Add(Reason("permission-denied", "Perch cannot move windows without Accessibility permission.", ("permission", "accessibility")));
            if (info.Id == ActionTable.TogglePin && Permission(ctx, "screenRecording") == "denied")
                reasons.Add(Reason("permission-denied", "Always On Top needs Screen Recording permission to show the live copy.", ("permission", "screenRecording")));
            var d = Look(h);
            try
            {
                var r = WindowTargeting.Resolve(target, d.Windows, d.Displays, d.FrontId, ctx.Fuzzy, ctx.Exact);
                if (!r.Window.CanMove && info.Id != ActionTable.TogglePin)
                    reasons.Add(Reason("permission-denied", "Perch cannot move that window.", ("permission", r.Window.Elevated == true ? "unelevated-window" : "accessibility")));
            }
            catch (ApiFailure f) { reasons.Add(Reason(ErrorCodes.Name(f.Failure.Code), f.Failure.Message)); }
        }
        return RouteResult.Ok(new JsonObject { ["id"] = info.Id, ["canRun"] = reasons.Count == 0, ["reasons"] = reasons });
    }

    private async Task<RouteResult> ActionRun(RouteContext ctx)
    {
        var h = Host(ctx);
        var (info, how) = FindAction(ctx, ctx.Param("id"));
        ctx.Matched = how;
        var target = TargetSpec.Parse(ctx.Body, ctx.Request.Query);
        if (ctx.Body["dryRun"] is { } dv && !(dv is JsonValue jv && jv.TryGetValue<bool>(out _)))
            throw Failure.Invalid("dryRun must be true or false.", "wrong-type", member: "dryRun").Throw();
        var dry = ctx.DryRun || (ctx.Body["dryRun"] is JsonValue bv && bv.TryGetValue<bool>(out var b) && b);

        if (!info.Available(ctx.Host.Platform))
            throw Failure.Unsupported("action:" + info.Id, ctx.Host.Platform, info.WindowsReason ?? "This action is not available on this platform.").Throw();
        if (!info.Runnable) throw NotRunnable(info).Throw();
        if (!target.IsEmpty && !info.Targetable) throw NotTargetable(info).Throw();
        if (await IsPausedAsync(ctx).ConfigureAwait(false)) throw new Failure(ErrorCode.Busy, "Perch is paused.", null, "perch perch resume").Throw();

        if (!info.Targetable)
        {
            if (dry) return RouteResult.Ok(new JsonObject { ["action"] = info.Id, ["title"] = info.Title, ["wouldRun"] = true, ["dryRun"] = true, ["message"] = $"Would run {info.Title}" });
            var result = await ctx.Host.ExecuteAsync(new AutomationInvocation("action.run", new Dictionary<string, JsonNode?> { ["id"] = info.Id })).ConfigureAwait(false);
            ctx.S.AfterCommand?.Invoke();
            if (!result.Ok)
            {
                var text = result.Error ?? "That did not work.";
                if (result.ServerFault) throw new Failure(ErrorCode.Internal, text).Throw();
                if (result.Code != null && ErrorCodes.TryParse(result.Code, out var code))
                    throw (code == ErrorCode.NotFound ? Failure.NotFound("action", info.Id, text) : new Failure(code, text)).Throw();
                throw Failure.Validation(text, Failure.Problem("action.run", "rejected", text)).Throw();
            }
            return RouteResult.Ok(new JsonObject { ["action"] = info.Id, ["title"] = info.Title, ["ran"] = true, ["message"] = result.Message });
        }

        RequireAccessibility(ctx);
        var d = Look(h);
        var resolved = WindowTargeting.Resolve(target, d.Windows, d.Displays, d.FrontId, ctx.Fuzzy, ctx.Exact);
        var w = resolved.Window;

        if (dry)
        {
            var plan = new JsonObject
            {
                ["action"] = info.Id, ["title"] = info.Title, ["wouldRun"] = true, ["dryRun"] = true, ["window"] = WindowJson(h, w, d), ["matched"] = resolved.Matched,
                ["message"] = $"Would run {info.Title} on {Who(w)}",
            };
            if (info.Layout != null && PlannedFrame(info.Layout, w, d) is { } rect) plan["frame"] = rect.ToJson();
            if (info.Id == ActionTable.TogglePin) plan["wouldPin"] = !d.Pinned.Contains(w.Id);
            return RouteResult.Ok(plan);
        }
        if ((info.Layout != null || info.Id == ActionTable.Minimise) && !w.CanMove) throw CannotMove(w).Throw();

        bool? pinNow = null;
        WindowRecord after;
        var extra = new JsonObject();
        if (info.Layout != null) after = await OnHost(() => h.ApplyLayout(info.Layout, w.Id)).ConfigureAwait(false);
        else if (info.Id == ActionTable.Minimise) after = await OnHost(() => h.Minimise(w.Id)).ConfigureAwait(false);
        else
        {
            var was = d.Pinned.Contains(w.Id);
            var o = await OnHost(() => was ? h.Unpin(w.Id) : h.Pin(w.Id)).ConfigureAwait(false);
            pinNow = !was;
            extra = new JsonObject { ["pinned"] = !was, ["changed"] = o.Changed, ["mode"] = h.PinMode };
            after = w;
        }
        var d2 = Look(h);
        if (pinNow is { } pn) { if (pn) d2.Pinned.Add(after.Id); else d2.Pinned.Remove(after.Id); }
        var data = new JsonObject
        {
            ["action"] = info.Id, ["title"] = info.Title, ["ran"] = true, ["window"] = WindowJson(h, after, d2), ["matched"] = resolved.Matched,
            ["message"] = pinNow == null ? $"{info.Title}: {Who(after)}" : $"{(pinNow == true ? "Pinned" : "Unpinned")} {Who(after)}",
        };
        foreach (var kv in extra) data[kv.Key] = kv.Value?.DeepClone();
        return RouteResult.Ok(data);
    }

    /// <summary>Run a host call off the request thread (the host hops to the UI thread itself).</summary>
    private static Task<T> OnHost<T>(Func<T> work) => Task.Run(work);

    /// <summary>The frame a layout would give a window, or null when it cannot be told in advance (restore).</summary>
    private static WRect? PlannedFrame(string layout, WindowRecord window, Desktop d)
    {
        var on = DisplayCatalog.Holding(window.Frame, d.Displays);
        if (on == null) return null;
        if (layout is "nextDisplay" or "previousDisplay")
        {
            var at = d.Displays.FindIndex(x => x.Id == on.Id);
            if (d.Displays.Count < 2 || at < 0) return null;
            var step = layout == "nextDisplay" ? 1 : -1;
            var other = d.Displays[(at + step + d.Displays.Count) % d.Displays.Count];
            return LayoutMath.Moved(window.Frame, on.Record.Usable, other.Record.Usable);
        }
        return LayoutMath.Target(layout, on.Record.Usable, window.Frame);
    }

    // ---- place, focus, pin

    private (ResolvedWindow Resolved, Desktop D) WindowFor(RouteContext ctx, IWindowsAreaHost h, string? id)
    {
        var d = Look(h);
        var target = TargetSpec.Parse(ctx.Body, ctx.Request.Query);
        if (id != null)
        {
            if (WindowIds.Normalise(id) == null) throw Failure.Invalid("A window is given by its id, such as w4182.", "bad-window-id", member: "id", hint: "perch window list shows the ids.").Throw();
            target = new TargetSpec(Window: id);
        }
        return (WindowTargeting.Resolve(target, d.Windows, d.Displays, d.FrontId, ctx.Fuzzy, ctx.Exact), d);
    }

    private async Task<RouteResult> WindowPlace(RouteContext ctx, string? id)
    {
        var h = Host(ctx);
        RequireAccessibility(ctx);
        var b = ctx.Body;
        var hasFrame = b["frame"] != null;
        var hasParts = new[] { "x", "y", "w", "h" }.Any(k => b[k] != null);
        string? layoutText = null;
        if (b["layout"] != null)
        {
            if (b["layout"] is JsonValue lv && lv.TryGetValue<string>(out var ls)) layoutText = ls;
            else throw Failure.Invalid("layout must be text.", "wrong-type", member: "layout").Throw();
        }
        var kinds = new[] { layoutText != null, hasFrame, hasParts }.Count(x => x);
        if (kinds > 1) throw Failure.Invalid("Give a layout, a frame, or x, y, w and h: one of them.", "conflicting-members", member: "layout").Throw();
        if (kinds == 0 && b["toDisplay"] == null) throw Failure.Invalid("Say where to put the window: layout, frame, x, y, w or h, or toDisplay.", "missing-member", member: "layout").Throw();

        var (resolved, d) = WindowFor(ctx, h, id);
        var w = resolved.Window;

        NumberedDisplay? toDisplay = null;
        if (b["toDisplay"] is { } td)
        {
            string? text = null;
            if (td is JsonValue tv) { if (tv.TryGetValue<string>(out var s)) text = s; else if (tv.TryGetValue<double>(out var n)) text = ((long)n).ToString(CultureInfo.InvariantCulture); }
            if (text == null) throw Failure.Invalid("toDisplay must be a display ref.", "wrong-type", member: "toDisplay").Throw();
            toDisplay = DisplayCatalog.Resolve(text, d.Displays, ctx.Fuzzy, ctx.Exact).Display;
        }
        var from = DisplayCatalog.Holding(w.Frame, d.Displays);

        string? layout = null;
        WRect? frame = null;
        if (layoutText != null)
        {
            var name = LayoutNames.Normalise(layoutText);
            if (name == null)
                throw (Failure.Validation($"Unknown layout \"{layoutText}\".", Failure.Problem("layout", "not-allowed", "Not a layout.", new JsonArray(LayoutNames.All.Select(n => (JsonNode?)JsonValue.Create(n)).ToArray()))) with { Hint = "perch window layouts lists them." }).Throw();
            layout = name;
            if (toDisplay != null && name is "nextDisplay" or "previousDisplay" or "restoreWindow")
                throw Failure.Invalid($"{name} cannot be combined with toDisplay.", "conflicting-members", member: "toDisplay").Throw();
            if (toDisplay != null && toDisplay.Id != from?.Id)
            {
                frame = LayoutMath.Target(name, toDisplay.Record.Usable, w.Frame);
                layout = null;
            }
        }
        else if (hasFrame || hasParts)
        {
            if (hasFrame)
                frame = WRect.Parse(b["frame"]) ?? throw Failure.Invalid("frame is {x, y, w, h} or the text x,y,w,h.", "wrong-type", member: "frame").Throw();
            else
            {
                var r = w.Frame;
                foreach (var key in new[] { "x", "y", "w", "h" })
                {
                    if (b[key] is not { } v) continue;
                    if (v is not JsonValue jv || !jv.TryGetValue<double>(out var num)) throw Failure.Invalid($"{key} must be a number.", "wrong-type", member: key).Throw();
                    r = key switch { "x" => r with { X = num }, "y" => r with { Y = num }, "w" => r with { W = num }, _ => r with { H = num } };
                }
                frame = r;
            }
        }
        else if (toDisplay != null && from != null) frame = LayoutMath.Moved(w.Frame, from.Record.Usable, toDisplay.Record.Usable);

        if (frame is { } fr)
        {
            var problems = new List<JsonObject>();
            if (!(double.IsFinite(fr.W) && double.IsFinite(fr.H) && double.IsFinite(fr.X) && double.IsFinite(fr.Y))) problems.Add(Failure.Problem("frame", "not-a-number", "x, y, w and h must be numbers."));
            else if (fr.W < 1 || fr.H < 1) problems.Add(Failure.Problem("frame", "out-of-range", "w and h must be at least 1.", min: 1));
            if (problems.Count > 0) throw Failure.Validation("That frame is not acceptable.", problems.ToArray()).Throw();
        }
        var dry = ctx.DryRun || (b["dryRun"] is JsonValue dvv && dvv.TryGetValue<bool>(out var dbool) && dbool);
        if (dry)
        {
            var plan = new JsonObject { ["wouldRun"] = true, ["dryRun"] = true, ["window"] = WindowJson(h, w, d), ["matched"] = resolved.Matched, ["message"] = $"Would place {Who(w)}" };
            if (layout != null && PlannedFrame(layout, w, d) is { } pf) { plan["frame"] = pf.ToJson(); plan["layout"] = layout; }
            else if (frame is { } f2) plan["frame"] = f2.ToJson();
            return RouteResult.Ok(plan);
        }
        if (!w.CanMove) throw CannotMove(w).Throw();
        WindowRecord after;
        if (layout != null) { var l = layout; after = await OnHost(() => h.ApplyLayout(l, w.Id)).ConfigureAwait(false); }
        else if (frame is { } placeFrame) after = await OnHost(() => h.Place(placeFrame, w.Id)).ConfigureAwait(false);
        else throw new Failure(ErrorCode.Internal, "Nothing to do.").Throw();
        var data = new JsonObject { ["window"] = WindowJson(h, after, Look(h)), ["matched"] = resolved.Matched, ["message"] = $"Placed {Who(after)}" };
        if (layout != null) data["layout"] = layout;
        return RouteResult.Ok(data);
    }

    private async Task<RouteResult> WindowFocus(RouteContext ctx, string? id)
    {
        var h = Host(ctx);
        RequireAccessibility(ctx);
        var (resolved, _) = WindowFor(ctx, h, id);
        var after = await OnHost(() => h.Focus(resolved.Window.Id)).ConfigureAwait(false);
        return RouteResult.Ok(new JsonObject { ["window"] = WindowJson(h, after, Look(h)), ["matched"] = resolved.Matched, ["message"] = $"Focused {Who(after)}" });
    }

    private async Task<RouteResult> WindowPin(RouteContext ctx, string? id, bool pin)
    {
        var h = Host(ctx);
        var (resolved, d) = WindowFor(ctx, h, id);
        var w = resolved.Window;
        var was = d.Pinned.Contains(w.Id);
        PinOutcome outcome;
        if (pin) outcome = was ? new PinOutcome(false) : await OnHost(() => h.Pin(w.Id)).ConfigureAwait(false);
        else outcome = was ? await OnHost(() => h.Unpin(w.Id)).ConfigureAwait(false) : new PinOutcome(false);
        var d2 = Look(h);
        if (pin) d2.Pinned.Add(w.Id); else d2.Pinned.Remove(w.Id);
        var current = d2.Windows.FirstOrDefault(x => x.Id == w.Id) ?? w;
        return RouteResult.Ok(new JsonObject
        {
            ["window"] = WindowJson(h, current, d2), ["pinned"] = pin, ["changed"] = outcome.Changed, ["mode"] = h.PinMode, ["matched"] = resolved.Matched,
            ["message"] = outcome.Changed ? $"{(pin ? "Pinned" : "Unpinned")} {Who(w)}" : $"{Who(w)} {(pin ? "is already pinned" : "is not pinned")}",
        });
    }
}
