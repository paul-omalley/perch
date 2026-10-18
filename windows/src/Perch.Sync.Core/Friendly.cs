namespace Perch.Sync.Core;

/// <summary>How a moment reads in the pages: "5 minutes ago".</summary>
public static class Friendly
{
    public static string Ago(DateTimeOffset when, DateTimeOffset? now = null)
    {
        var span = (now ?? DateTimeOffset.UtcNow) - when;
        if (span.TotalSeconds < 45) return "just now";
        if (span.TotalMinutes < 90) return $"{Math.Max(1, (int)Math.Round(span.TotalMinutes))} minutes ago";
        if (span.TotalHours < 36) return $"{(int)Math.Round(span.TotalHours)} hours ago";
        if (span.TotalDays < 45) return $"{(int)Math.Round(span.TotalDays)} days ago";
        return when.ToLocalTime().ToString("d MMM yyyy");
    }

    public static string When(DateTimeOffset when) => when.ToLocalTime().ToString("d MMM yyyy, h:mm tt");

    public static string Size(long bytes) => bytes < 1024 ? $"{bytes} B" : bytes < 1024 * 1024 ? $"{bytes / 1024.0:0.#} KB" : $"{bytes / 1024.0 / 1024.0:0.#} MB";
}

