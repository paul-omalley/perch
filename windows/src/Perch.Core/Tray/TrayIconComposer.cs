namespace Perch.Core.Tray;

/// <summary>The tray art the program ships (256 pixel masters; see windows/tools/make-tray-art.py). Missing art falls back to a drawn mouse.</summary>
public sealed record TrayArtSet(
    Pixmap? Bird, Pixmap? BirdOnMouse, Pixmap? ColourBird,
    Pixmap? Bag = null, Pixmap? BagBeans = null, Pixmap? BagColour = null, Pixmap? BagBeansColour = null)
{
    public static readonly TrayArtSet Empty = new(null, null, null);

    public Pixmap? For(TrayPicture picture) => picture switch
    {
        TrayPicture.Bird => Bird,
        TrayPicture.BirdOnMouse => BirdOnMouse,
        TrayPicture.ColourBird => ColourBird,
        TrayPicture.Bag => Bag,
        TrayPicture.BagColour => BagColour,
        _ => null,
    };

    public Pixmap? AwakeBag(TrayPicture picture) => picture switch
    {
        TrayPicture.Bag => BagBeans ?? Bag,
        TrayPicture.BagColour => BagBeansColour ?? BagColour,
        _ => null,
    };
}

/// <summary>
/// Draws the tray icon at any pixel size: the chosen picture, with Keep Awake's mark when it is on. Nothing here touches GDI+ or the registry;
/// the result is a <see cref="Pixmap"/> the Windows side turns into an icon. The Keep Awake marks follow the Mac's (<c>MenuBarIcon.swift</c>), with
/// an amber cup or coffee bean in place of the Mac's tinted one.
/// </summary>
public static class TrayIconComposer
{
    /// <summary>
    /// The icon for a picture at <paramref name="size"/> pixels. <paramref name="ink"/> colours the one-colour pictures (see <see cref="TrayInk.For"/>);
    /// <paramref name="awake"/> is how Keep Awake is shown, or <see cref="TrayAwakeStyle.None"/> when it is off.
    /// </summary>
    public static Pixmap Compose(TrayPicture picture, TrayAwakeStyle awake, int size, Rgb ink, TrayArtSet art)
    {
        var s = (double)size;
        var canvas = new Pixmap(size, size);
        // Zip bags fill with coffee beans for any non-None Keep Awake style (matching Mac MenuBarIcon.swift).
        if (TrayPictures.IsBag(picture))
        {
            var rect = new RectF(0, 0, s, s);
            var master = awake == TrayAwakeStyle.None ? art.For(picture) : art.AwakeBag(picture);
            if (master is not null)
            {
                canvas.SourceOver(picture == TrayPicture.BagColour
                    ? Pixmap.Scaled(master, rect, size, size)
                    : Pixmap.Scaled(master, rect, size, size, ink));
            }
            else
            {
                canvas.SourceOver(Pixmap.Solid(TrayArt.Silhouette(TrayPicture.Mouse, rect, size), ink));
            }
            return canvas;
        }
        switch (awake)
        {
            case TrayAwakeStyle.OnCup:
                var side = (TrayPictures.UsesBirdArt(picture) ? 0.58 : 0.52) * s;
                canvas.SourceOver(Picture(picture, new RectF((s - side) / 2, 0, side, side), size, ink, art));
                canvas.SourceOver(Cup(new RectF(0.139 * s, 0.54 * s, 0.722 * s, 0.43 * s), size, TrayInk.Amber));
                break;
            case TrayAwakeStyle.CupBadge:
                canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art));
                var badge = new RectF(0.49 * s, 0.6 * s, 0.49 * s, 0.38 * s);
                canvas.Erase(Mask.Of(size, size, TrayArt.CupHalo(badge, Math.Max(0.075 * s, 1.1))));
                canvas.SourceOver(Cup(badge, size, TrayInk.Amber));
                break;
            case TrayAwakeStyle.Solid:
                var square = Mask.Of(size, size, Shape.RoundedRect(new RectF(0.5 / 18 * s, 0.5 / 18 * s, 17.0 / 18 * s, 17.0 / 18 * s), 4.5 / 18 * s));
                canvas.SourceOver(Pixmap.Solid(square, TrayInk.Amber));
                var inner = new RectF(0, 0, s, s).Inset(2.6 / 18 * s);
                canvas.Erase(PictureMask(picture, inner, size, art));
                break;
            case TrayAwakeStyle.Beans:
                canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art));
                // Matches Mac NSRect(x: 8.9, y: 0.6, w: 8.2, h: 6.2) in 18x18 bottom-up coords.
                var beanRect = new RectF(8.9 / 18 * s, 11.2 / 18 * s, 8.2 / 18 * s, 6.2 / 18 * s);
                canvas.Erase(Mask.Of(size, size, TrayArt.BeanHalo(beanRect, Math.Max(0.075 * s, 1.1))));
                canvas.SourceOver(Pixmap.Solid(TrayArt.Bean(beanRect, size), TrayInk.Amber));
                break;
            default:
                canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art));
                break;
        }
        return canvas;
    }

    /// <summary>The picture alone, in a rectangle of the canvas.</summary>
    private static Pixmap Picture(TrayPicture picture, RectF rect, int size, Rgb ink, TrayArtSet art)
    {
        if (picture == TrayPicture.ColourBird && art.ColourBird is { } colour) return Pixmap.Scaled(colour, rect, size, size);
        if (picture == TrayPicture.BagColour && art.BagColour is { } bagColour) return Pixmap.Scaled(bagColour, rect, size, size);
        if (picture == TrayPicture.Bag && art.Bag is { } bag) return Pixmap.Scaled(bag, rect, size, size, ink);
        return Pixmap.Solid(PictureMask(picture, rect, size, art), ink);
    }

    /// <summary>The shape of a one-colour picture: the bird art's alpha, or a drawn silhouette.</summary>
    private static Mask PictureMask(TrayPicture picture, RectF rect, int size, TrayArtSet art)
    {
        if (TrayPictures.UsesBirdArt(picture))
        {
            var master = picture == TrayPicture.ColourBird ? art.Bird ?? art.ColourBird : art.For(picture);
            if (master is not null) return Pixmap.Scaled(master, rect, size, size, TrayInk.White).AlphaMask();
            picture = TrayPicture.Mouse;
        }
        return TrayArt.Silhouette(picture, rect, size);
    }

    private static Pixmap Cup(RectF rect, int size, Rgb colour) => Pixmap.Solid(TrayArt.Cup(rect, size), colour);
}

/// <summary>The drawn pictures (mouse, trackball, keyboard) and the cup: simple filled silhouettes with a few cut-outs, like the bird.</summary>
public static class TrayArt
{
    private static (double X, double Y) At(RectF r, double u, double v) => (r.X + u / 100.0 * r.W, r.Y + v / 100.0 * r.H);

    /// <summary>A detail of the picture, <paramref name="design"/> long on a 100 unit grid but never thinner than a pixel on screen.</summary>
    private static double Thick(RectF r, double design) => Math.Max(design / 100.0 * Math.Min(r.W, r.H), 1.05);

    public static Mask Silhouette(TrayPicture picture, RectF rect, int size) => picture switch
    {
        TrayPicture.Trackball => Trackball(rect, size),
        TrayPicture.Keyboard => Keyboard(rect, size),
        _ => Mouse(rect, size),
    };

    private static Func<double, double, bool> Rounded(RectF r, double u0, double v0, double u1, double v1, double radius, double bottomRadius = -1)
    {
        var (x0, y0) = At(r, u0, v0); var (x1, y1) = At(r, u1, v1);
        var box = new RectF(x0, y0, x1 - x0, y1 - y0);
        var k = Math.Min(r.W, r.H) / 100.0;
        return bottomRadius < 0 ? Shape.RoundedRect(box, radius * k) : Shape.RoundedRect(box, radius * k, bottomRadius * k);
    }

    /// <summary>A mouse seen from above: a tall rounded body with the button seam and the wheel cut out.</summary>
    private static Mask Mouse(RectF r, int size)
    {
        var body = Mask.Of(size, size, Rounded(r, 22, 3, 78, 97, 28));
        // The seams are whole pixels wide and sit on pixel centres, so they stay crisp instead of turning into grey smears.
        var w = Math.Max(1, Math.Round(Thick(r, 6)));
        double Snap(double v) => w % 2 == 1 ? Math.Floor(v) + 0.5 : Math.Round(v);
        var seamY = Snap(At(r, 50, 45).Y); var seamX = Snap(At(r, 50, 45).X);
        var seamH = Shape.Stroke(new[] { (At(r, 10, 45).X, seamY), (At(r, 90, 45).X, seamY) }, w);
        var seamV = Shape.Stroke(new[] { (seamX, At(r, 50, 0).Y), (seamX, seamY) }, w);
        var wheel = Rounded(r, 44, 12, 56, 32, 6);
        bool Cut(double x, double y) => seamH(x, y) || seamV(x, y) || wheel(x, y);
        return body.Minus(Mask.Of(size, size, Cut));
    }

    /// <summary>A trackball: a rounded base with the big ball rising out of it, a thin gap round the ball.</summary>
    private static Mask Trackball(RectF r, int size)
    {
        var (cx, cy) = At(r, 50, 35); var k = Math.Min(r.W, r.H) / 100.0;
        var gap = Thick(r, 6);
        var baseShape = Mask.Of(size, size, Rounded(r, 3, 50, 97, 97, 20, 16));
        var cut = Mask.Of(size, size, Shape.Ellipse(cx, cy, 31 * k + gap, 31 * k + gap));
        var ball = Mask.Of(size, size, Shape.Ellipse(cx, cy, 31 * k, 31 * k));
        return baseShape.Minus(cut).Plus(ball);
    }

    /// <summary>A keyboard from above: a wide rounded slab with rows of keys cut out (fewer, bigger keys when the icon is small).</summary>
    private static Mask Keyboard(RectF r, int size)
    {
        var body = Mask.Of(size, size, Rounded(r, 2, 22, 98, 78, 9));
        var holes = new List<Func<double, double, bool>>();
        if (Math.Min(r.W, r.H) >= 24)
        {
            // Three rows: two of five keys and a space bar.
            for (var row = 0; row < 2; row++)
                for (var key = 0; key < 5; key++)
                {
                    var u = 12 + key * 15.5;
                    holes.Add(Rounded(r, u, 32 + row * 13, u + 11.5, 32 + row * 13 + 9, 2.5));
                }
            holes.Add(Rounded(r, 27, 59, 73, 67, 2.5));
        }
        else
        {
            // Small: one row of four keys and a space bar.
            for (var key = 0; key < 4; key++)
            {
                var u = 11 + key * 20;
                holes.Add(Rounded(r, u, 32, u + 14, 47, 3));
            }
            holes.Add(Rounded(r, 26, 56, 74, 67, 3));
        }
        return body.Minus(Mask.Of(size, size, (x, y) => holes.Any(h => h(x, y))));
    }

    /// <summary>A small coffee cup (body, rim and handle) fitted into the box, the Mac's cup turned the right way up for a top-left origin.</summary>
    public static Mask Cup(RectF box, int size)
    {
        var (bodyShape, handle) = CupShapes(box);
        return Mask.Of(size, size, (x, y) => bodyShape(x, y) || handle(x, y));
    }

    /// <summary>
    /// The cup's box and a margin of <paramref name="margin"/> pixels round it, with rounded corners, for clearing a ring in whatever is behind a badge.
    /// (A shape that only hugged the cup left stray slivers of the picture between the cup and the corner of the icon.)
    /// </summary>
    public static Func<double, double, bool> CupHalo(RectF box, double margin) =>
        Shape.RoundedRect(new RectF(box.X - margin, box.Y - margin, box.W + 2 * margin, box.H + 2 * margin), margin * 3);

    /// <summary>A tilted coffee bean with an S-curve seam cut out, matching Mac MenuBarIcon.swift.</summary>
    public static Mask Bean(RectF box, int size)
    {
        double cx = box.X + box.W / 2.0, cy = box.Y + box.H / 2.0;
        double rx = box.W / 2.0, ry = box.H / 2.0;
        // Top-down Y negates the Mac's +24 degree tilt.
        double angle = -24.0 * Math.PI / 180.0;
        double cos = Math.Cos(-angle), sin = Math.Sin(-angle);
        var seamPts = Shape.Curve((-rx * 0.85, 0), (-rx * 0.25, -ry * 0.45), (rx * 0.25, ry * 0.45), (rx * 0.85, 0), 14);
        var seam = Shape.Stroke(seamPts, Math.Max(box.H * 0.14, 1.0));
        return Mask.Of(size, size, (x, y) =>
        {
            double dx = x - cx, dy = y - cy;
            double lx = dx * cos - dy * sin;
            double ly = dx * sin + dy * cos;
            double nx = lx / rx, ny = ly / ry;
            return nx * nx + ny * ny <= 1.0 && !seam(lx, ly);
        });
    }

    public static Func<double, double, bool> BeanHalo(RectF box, double margin)
    {
        double cx = box.X + box.W / 2.0, cy = box.Y + box.H / 2.0;
        double rx = box.W / 2.0 + margin, ry = box.H / 2.0 + margin;
        double angle = -24.0 * Math.PI / 180.0;
        double cos = Math.Cos(-angle), sin = Math.Sin(-angle);
        return (x, y) =>
        {
            double dx = x - cx, dy = y - cy;
            double lx = dx * cos - dy * sin;
            double ly = dx * sin + dy * cos;
            double nx = lx / rx, ny = ly / ry;
            return nx * nx + ny * ny <= 1.0;
        };
    }

    private static (Func<double, double, bool> Body, Func<double, double, bool> Handle) CupShapes(RectF box)
    {
        var (body, handle, _, width) = CupParts(box);
        return (body, Shape.Stroke(handle, width));
    }

    private static (Func<double, double, bool> Body, List<(double X, double Y)> Handle, List<(double X, double Y)> Outline, double HandleWidth) CupParts(RectF box)
    {
        var bodyW = box.W * 0.76;
        double left = box.X, right = box.X + bodyW, top = box.Y, bottom = box.Bottom, h = box.H;
        var pts = new List<(double X, double Y)> { (left, top), (right, top), (right - bodyW * 0.10, bottom - h * 0.28) };
        pts.AddRange(Shape.Curve((right - bodyW * 0.10, bottom - h * 0.28), (right - bodyW * 0.14, bottom - h * 0.06), (right - bodyW * 0.20, bottom), (right - bodyW * 0.32, bottom), 8).Skip(1));
        pts.Add((left + bodyW * 0.32, bottom));
        pts.AddRange(Shape.Curve((left + bodyW * 0.32, bottom), (left + bodyW * 0.20, bottom), (left + bodyW * 0.14, bottom - h * 0.06), (left + bodyW * 0.10, bottom - h * 0.28), 8).Skip(1));
        var bodyShape = Shape.Polygon(pts);
        // The handle: a stroked curve out of the right of the body and back in.
        var handle = Shape.Curve((right - 0.2, top + h * 0.22), (box.Right + 0.04 * box.W, top + h * 0.15), (box.Right + 0.01 * box.W, top + h * 0.6), (right - bodyW * 0.08, top + h * 0.6), 14);
        var outline = new List<(double X, double Y)>(pts) { pts[0] };
        return (bodyShape, handle, outline, Math.Max(h * 0.17, 1.15));
    }
}
