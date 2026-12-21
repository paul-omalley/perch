namespace Perch.Logitech.Core;

public readonly record struct HidppReceiverIdentity(int LocationId, int ProductId, string? Serial)
{
    public bool IsSameReceiver(HidppReceiverIdentity other)
    {
        if (LocationId != other.LocationId || ProductId != other.ProductId) return false;
        if (Serial != null && other.Serial != null) return Serial == other.Serial;
        return true;
    }
}

/// <summary>Ensures a device paired to a receiver with multiple HID++ interfaces is claimed by only one link.</summary>
public sealed class HidppSlotClaims
{
    private readonly List<(HidppReceiverIdentity Receiver, byte Index, int Link)> claims = new();

    public bool Claim(HidppReceiverIdentity receiver, byte index, int link)
    {
        var current = Owner(receiver, index);
        if (current is { } owner) return owner == link;
        claims.Add((receiver, index, link));
        return true;
    }

    public List<(HidppReceiverIdentity Receiver, byte Index)> Release(int link)
    {
        var freed = claims.Where(c => c.Link == link).Select(c => (c.Receiver, c.Index)).ToList();
        claims.RemoveAll(c => c.Link == link);
        return freed;
    }

    public int? Owner(HidppReceiverIdentity receiver, byte index)
    {
        foreach (var c in claims)
            if (c.Index == index && c.Receiver.IsSameReceiver(receiver))
                return c.Link;
        return null;
    }
}
