using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>Who is asking (contract section 2): the HTTP server with its token, a perch:// link, or a Shortcuts intent. None means no Authorization header.</summary>
public enum Channel { Token, Link, Shortcut, None }

/// <summary>Contract section 4. Destructive is token-only and needs <c>confirm: true</c>.</summary>
public enum Tier { Safe, Guarded, Destructive }

public static class Tiers
{
    public static string Name(Tier t) => t switch { Tier.Safe => "safe", Tier.Guarded => "guarded", _ => "destructive" };
    public static Tier Max(Tier a, Tier b) => a >= b ? a : b;
    public static Tier? Parse(string? s) => s?.ToLowerInvariant() switch { "safe" => Tier.Safe, "guarded" => Tier.Guarded, "destructive" => Tier.Destructive, _ => null };
    public static string ChannelName(Channel c) => c switch { Channel.Token => "token", Channel.Link => "link", Channel.Shortcut => "shortcut", _ => "none" };
    public static Channel? ParseChannel(string? s) => s?.ToLowerInvariant() switch { "token" => Channel.Token, "link" => Channel.Link, "shortcut" => Channel.Shortcut, "none" => Channel.None, _ => null };

    public static Tier FromSafety(AutomationSafety s) => s == AutomationSafety.Safe ? Tier.Safe : Tier.Guarded;
}

/// <summary>The one place that decides whether a channel may do something of a tier. Links: safe, or guarded when "Let links run any command" is on, never destructive.
/// Shortcuts: safe and guarded (Shortcuts asks for confirmation itself), never destructive. The token: everything, but destructive still needs confirm.</summary>
public static class TierPolicy
{
    public static Failure? Check(Tier tier, Channel channel, AutomationSwitches switches, string? reason = null)
    {
        var allowed = channel switch
        {
            Channel.Token => true,
            Channel.Link => tier == Tier.Safe || (tier == Tier.Guarded && switches.LinksRunAny),
            Channel.Shortcut => tier != Tier.Destructive,
            _ => false,
        };
        if (allowed) return null;
        var d = new JsonObject { ["tier"] = Tiers.Name(tier), ["channel"] = Tiers.ChannelName(channel) };
        if (reason != null) d["reason"] = reason;
        var message = tier == Tier.Destructive
            ? "That can only be done with the token, never from a link or a shortcut."
            : channel == Channel.Link ? "A link is not allowed to run that. You can allow it in Settings, Automation." : "That is not allowed from here.";
        return new Failure(ErrorCode.TierDenied, message, d, tier == Tier.Guarded && channel == Channel.Link ? "Turn on \"Let links run any command\" in Settings, Automation." : null);
    }
}
