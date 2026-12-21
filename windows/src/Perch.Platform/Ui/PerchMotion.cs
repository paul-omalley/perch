using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Perch.Core.Design;

namespace Perch.Platform.Ui;

/// <summary>
/// How Perch moves on Windows (docs/design-system.md, Motion). The Mac uses springs; WPF has none, so each token is an eased animation of 150 to 250
/// ms with the same intent: <c>State</c> for any change of state, <c>Momentum</c> only after a drag is let go (a little overshoot, because the hand
/// threw it), <c>Quick</c> for hover and the release of a press, <c>Page</c> for moving between pages. The durations come from
/// <see cref="PerchMotionTokens"/> (a spring's response in seconds is used as the duration, clamped to the 150 to 250 ms band).
///
/// Nothing moves when Windows has "Show animations" off (<see cref="SystemParameters.ClientAreaAnimation"/>) or a high contrast theme is on: the
/// value is set at once, and a page change is a short cross-fade or nothing. Every helper here is safe to call at any time and never throws.
/// </summary>
public static class PerchMotion
{
    /// <summary>True when movement should be replaced by a cross-fade or by nothing at all.</summary>
    public static bool Reduced => !SystemParameters.ClientAreaAnimation || SystemParameters.HighContrast;

    private static Duration Clamp(double seconds) => new(TimeSpan.FromSeconds(Math.Clamp(seconds, 0.15, 0.25)));

    public static readonly Duration State = Clamp(PerchMotionTokens.State.Seconds);
    public static readonly Duration Momentum = Clamp(PerchMotionTokens.Momentum.Seconds);
    public static readonly Duration Quick = new(TimeSpan.FromSeconds(0.15));
    public static readonly Duration Morph = new(TimeSpan.FromSeconds(0.20));
    public static readonly Duration FastEffects = new(TimeSpan.FromSeconds(0.10));
    public static readonly Duration Page = Clamp(PerchMotionTokens.Page.Seconds);
    public static readonly Duration ReducedFade = new(TimeSpan.FromSeconds(PerchMotionTokens.ReducedFadeSeconds));

    private static readonly IEasingFunction EaseOut = Freeze(new CubicEase { EasingMode = EasingMode.EaseOut });
    // A drag let go with some speed settles with a small overshoot.
    private static readonly IEasingFunction Overshoot = Freeze(new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.35 });
    private static readonly IEasingFunction MorphEase = Freeze(new BackEase { EasingMode = EasingMode.EaseOut, Amplitude = 0.25 });

    private static T Freeze<T>(T freezable) where T : Freezable { freezable.Freeze(); return freezable; }

    /// <summary>The easing for the settle after a drag let go: a little overshoot. Pass it with <see cref="Momentum"/>.</summary>
    public static IEasingFunction OvershootEasing => Overshoot;
    public static IEasingFunction MorphEasing => MorphEase;

    /// <summary>
    /// Moves a number property to a value. With <paramref name="smooth"/> off (or when motion is reduced) it is set at once. A new call takes over
    /// from wherever the old one had got to, so nothing has to finish before the next thing starts.
    /// </summary>
    public static void To(IAnimatable target, DependencyProperty property, double to, Duration? duration = null, IEasingFunction? easing = null,
                          bool smooth = true, Action? completed = null)
    {
        try
        {
            if (!smooth || Reduced)
            {
                target.BeginAnimation(property, null);
                ((DependencyObject)target).SetValue(property, to);
                completed?.Invoke();
                return;
            }
            // The property's own value becomes the target at once, and the animation carries the picture there from where it is now: so the value is
            // right when the animation ends (or is replaced by another), and a later plain assignment is never held off by a finished animation.
            var dependency = (DependencyObject)target;
            var from = dependency.GetValue(property) is double d ? d : to;
            dependency.SetValue(property, to);
            var animation = new DoubleAnimation { From = from, To = to, Duration = duration ?? State, EasingFunction = easing ?? EaseOut, FillBehavior = FillBehavior.Stop };
            if (completed != null) animation.Completed += (_, _) => completed();
            target.BeginAnimation(property, animation, HandoffBehavior.SnapshotAndReplace);
        }
        catch (Exception e) { Log.Warn("Motion: " + e.Message); completed?.Invoke(); }
    }

    /// <summary>Fades an element to an opacity. With reduced motion this is still a fade (that is what replaces movement), only without easing tricks.</summary>
    public static void Fade(UIElement element, double to, Duration? duration = null, Action? completed = null)
    {
        try
        {
            if (!SystemParameters.ClientAreaAnimation)
            {
                element.BeginAnimation(UIElement.OpacityProperty, null);
                element.Opacity = to;
                completed?.Invoke();
                return;
            }
            To(element, UIElement.OpacityProperty, to, duration ?? (Reduced ? ReducedFade : Quick), smooth: true, completed: completed);
        }
        catch (Exception e) { Log.Warn("Motion: " + e.Message); completed?.Invoke(); }
    }

    /// <summary>A translate transform on an element (made once, so it can be moved again and again).</summary>
    public static TranslateTransform Translate(UIElement element)
    {
        if (element.RenderTransform is TranslateTransform t && !t.IsFrozen) return t;
        var made = new TranslateTransform();
        element.RenderTransform = made;
        return made;
    }

    /// <summary>
    /// The page change, the same path on the Mac: going forward the new page comes in from the trailing edge while the old one drifts
    /// <see cref="PerchMotionTokens.PageParallax"/> of its width toward the leading edge and fades; going back runs the same path the other way.
    /// With reduced motion it is a cross-fade. The old page is removed (<paramref name="done"/>) when it has gone; input is never blocked.
    /// </summary>
    public static void SlidePages(FrameworkElement leaving, FrameworkElement arriving, bool forward, double width, Action done)
    {
        try
        {
            if (!SystemParameters.ClientAreaAnimation)
            {
                done();
                return;
            }
            if (Reduced || width < 40)
            {
                arriving.Opacity = 0;
                Fade(arriving, 1, ReducedFade);
                Fade(leaving, 0, ReducedFade, done);
                return;
            }
            var drift = width * PerchMotionTokens.PageParallax;
            var arrivingMove = Translate(arriving);
            var leavingMove = Translate(leaving);
            // Where each one starts: the arriving page off to the side, and (going back) the page before it just left of its place.
            arrivingMove.X = forward ? width : -drift;
            arriving.Opacity = forward ? 1 : 0;
            To(arrivingMove, TranslateTransform.XProperty, 0, Page);
            if (!forward) Fade(arriving, 1, Page);
            To(leavingMove, TranslateTransform.XProperty, forward ? -drift : width, Page);
            if (forward) Fade(leaving, 0, Page, done); else To(leaving, UIElement.OpacityProperty, 1, Page, completed: done);
        }
        catch (Exception e) { Log.Warn("Page slide: " + e.Message); done(); }
    }
}
