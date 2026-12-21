namespace Perch.Core.Tray;

/// <summary>
/// The art the program ships (the birds at 256 pixels, the zip bags at the Mac's 144; see windows/tools/make-tray-art.py). Any of them can be missing:
/// a bird or an empty bag then falls back to a drawn mouse, and a bag full of beans to the empty bag.
/// </summary>
public sealed record TrayArtSet(Pixmap? Bird, Pixmap? BirdOnMouse, Pixmap? ColourBird,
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

    /// <summary>A zip bag full of coffee beans (Keep Awake), or the empty bag when the full one is missing.</summary>
    public Pixmap? Full(TrayPicture picture) => picture switch
    {
        TrayPicture.Bag => BagBeans ?? Bag,
        TrayPicture.BagColour => BagBeansColour ?? BagColour,
        _ => For(picture),
    };
}

/// <summary>
/// Draws the tray icon at any pixel size: the chosen picture, with Keep Awake's mark when it is on. Nothing here touches GDI+ or the registry;
/// the result is a <see cref="Pixmap"/> the Windows side turns into an icon. The Keep Awake marks follow the Mac's (<c>MenuBarIcon.swift</c>), with
/// an amber cup in place of the Mac's tinted one.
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
        awake = TrayAwakeStyles.Effective(picture, awake);
        if (TrayPictures.IsBag(picture) && awake == TrayAwakeStyle.Beans)
        {
            // The zip bag has its own picture for Keep Awake, as on the Mac: the same bag full of coffee beans, at full size.
            canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art, full: true));
            return canvas;
        }
        switch (awake)
        {
            case TrayAwakeStyle.OnCup:
                // The picture sits on the rim of a cup, a little smaller to make room. The bird perches (its feet dip into the rim);
                // the drawn pictures stand on it.
                var side = (TrayPictures.UsesBirdArt(picture) ? 0.58 : 0.52) * s;
                canvas.SourceOver(Picture(picture, new RectF((s - side) / 2, 0, side, side), size, ink, art));
                canvas.SourceOver(Cup(new RectF(0.139 * s, 0.54 * s, 0.722 * s, 0.43 * s), size, TrayInk.Amber));
                break;
            case TrayAwakeStyle.CupBadge:
                canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art));
                // Clear a thin halo round the badge so it reads against the picture (the Mac clears a whole circle; on a full-size
                // picture that would bite too much out of it), then draw the cup in it.
                var badge = new RectF(0.49 * s, 0.6 * s, 0.49 * s, 0.38 * s);
                canvas.Erase(Mask.Of(size, size, TrayArt.CupHalo(badge, Math.Max(0.075 * s, 1.1))));
                canvas.SourceOver(Cup(badge, size, TrayInk.Amber));
                break;
            case TrayAwakeStyle.Solid:
                var square = Mask.Of(size, size, Shape.RoundedRect(new RectF(0.5 / 18 * s, 0.5 / 18 * s, 17.0 / 18 * s, 17.0 / 18 * s), 4.5 / 18 * s));
                canvas.SourceOver(Pixmap.Solid(square, TrayInk.Amber));
                var inner = new RectF(0, 0, s, s).Inset(2.6 / 18 * s);
                // The picture is cut out of the square, the colour bird too: its coral and amber would melt into the amber at 16 pixels.
                canvas.Erase(PictureMask(picture, inner, size, art));
                break;
            case TrayAwakeStyle.Beans:
                // The Mac's bean badge: one coffee bean bottom right, tilted, with its seam cut through it, and a thin clear halo round it.
                canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art));
                var bean = new RectF(0.47 * s, 0.6 * s, 0.5 * s, 0.37 * s);
                canvas.Erase(Mask.Of(size, size, TrayArt.Bean(bean, Math.Max(0.075 * s, 1.1))));
                canvas.SourceOver(Pixmap.Solid(TrayArt.BeanMask(bean, size), TrayInk.Amber));
                break;
            default:
                canvas.SourceOver(Picture(picture, new RectF(0, 0, s, s), size, ink, art));
                break;
        }
        return canvas;
    }

    /// <summary>The picture alone, in a rectangle of the canvas.</summary>
    private static Pixmap Picture(TrayPicture picture, RectF rect, int size, Rgb ink, TrayArtSet art, bool full = false)
    {
        if (!TrayPictures.IsMonochrome(picture) && (full ? art.Full(picture) : art.For(picture)) is { } colour) return Pixmap.Scaled(colour, rect, size, size);
        return Pixmap.Solid(PictureMask(picture, rect, size, art, full), ink);
    }

    /// <summary>The shape of a one-colour picture: the art's alpha, or a drawn silhouette.</summary>
    private static Mask PictureMask(TrayPicture picture, RectF rect, int size, TrayArtSet art, bool full = false)
    {
        if (TrayPictures.UsesBirdArt(picture))
        {
            // The colour bird and the colour bag have no one-colour art of their own; their silhouettes are the one-colour bird and bag.
            var master = picture switch
            {
                TrayPicture.ColourBird => art.Bird ?? art.ColourBird,
                TrayPicture.BagColour => (full ? art.Full(TrayPicture.Bag) : art.Bag) ?? (full ? art.Full(picture) : art.BagColour),
                _ => full ? art.Full(picture) : art.For(picture),
            };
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

    /// <summary>
    /// A coffee bean fitted into the box, tilted as the Mac's badge is, with its curved seam cut through it. <paramref name="grow"/> widens it by that many
    /// pixels all round (with no seam), for clearing a halo in the picture behind the badge.
    /// </summary>
    public static Func<double, double, bool> Bean(RectF box, double grow)
    {
        var (cx, cy) = (box.X + box.W / 2, box.Y + box.H / 2);
        double rx = box.W / 2 + grow, ry = box.H / 2 + grow;
        // The Mac turns the bean 24 degrees anticlockwise with y up; with y down that is the same turn on screen, so the angle is negated.
        var (sin, cos) = Math.SinCos(-24 * Math.PI / 180);
        return (x, y) =>
        {
            double dx = x - cx, dy = y - cy;
            double u = dx * cos + dy * sin, v = -dx * sin + dy * cos;
            return u * u / (rx * rx) + v * v / (ry * ry) <= 1;
        };
    }

    /// <summary>The bean badge itself: the bean with its seam cut out.</summary>
    public static Mask BeanMask(RectF box, int size)
    {
        var (cx, cy) = (box.X + box.W / 2, box.Y + box.H / 2);
        var (sin, cos) = Math.SinCos(-24 * Math.PI / 180);
        (double X, double Y) Turn((double X, double Y) p)
        {
            double dx = p.X - cx, dy = p.Y - cy;
            return (cx + dx * cos - dy * sin, cy + dx * sin + dy * cos);
        }
        // The Mac's seam, from left to right through the middle with an S bend, flipped for a top-left origin.
        var seam = Shape.Curve(
            (box.X + box.W * 0.12, cy + box.H * 0.06), (cx - box.W * 0.1, box.Y + box.H * 0.1),
            (cx + box.W * 0.1, box.Bottom - box.H * 0.1), (box.Right - box.W * 0.12, cy - box.H * 0.06), 14).Select(Turn).ToList();
        var cut = Shape.Stroke(seam, Math.Max(box.H * 0.14, 0.9));
        var body = Bean(box, 0);
        return Mask.Of(size, size, (x, y) => body(x, y) && !cut(x, y));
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
