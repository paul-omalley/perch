using System.Text;
using Perch.Logitech.Core;

namespace Perch.Logitech;

/// <summary>Keeps the copy of a mouse's profile that is taken before anything is written to it, in Perch's data folder.</summary>
internal sealed class FileBackupSink : IBackupSink
{
    private readonly string folder;
    public FileBackupSink(string folder) { this.folder = folder; }

    public string Save(string fileName, string text)
    {
        Directory.CreateDirectory(folder);
        var safe = string.Concat(fileName.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '-' : c));
        var path = Path.Combine(folder, safe);
        File.WriteAllText(path, text, Encoding.UTF8);
        return path;
    }
}
