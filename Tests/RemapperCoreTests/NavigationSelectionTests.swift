import Foundation
import Testing
@testable import RemapperCore

// The rules behind the Material navigation rail and drawer: what is chosen, how focus roves, how items group, which form shows at a width, and
// the sizes and colours. Official values are in MaterialNavigationControls.swift.

@Suite("Navigation selection") struct NavigationSelectionTests {
    private typealias Item = NavigationItem<String>

    private static let items: [Item] = [
        Item(id: "home", title: "Home", systemImage: "house"),
        Item(id: "mouse", title: "Mouse", systemImage: "computermouse"),
        Item(id: "keys", title: "Keyboard", systemImage: "keyboard", isEnabled: false),
        Item(id: "audio", title: "Audio", systemImage: "speaker.wave.2"),
    ]

    // MARK: Roving

    @Test func tabLandsOnTheChosenItemOrTheFirstEnabledOne() {
        #expect(NavigationSelection.tabStop(selection: "audio", in: Self.items) == "audio")
        #expect(NavigationSelection.tabStop(selection: nil, in: Self.items) == "home")
        #expect(NavigationSelection.tabStop(selection: "keys", in: Self.items) == "home", "a disabled chosen item cannot take the stop")
        #expect(NavigationSelection.tabStop(selection: "missing", in: Self.items) == "home")
        #expect(NavigationSelection.tabStop(selection: "x", in: [Item]()) == nil)
        #expect(NavigationSelection.tabStop(selection: nil, in: [Item(id: "a", title: "A", systemImage: "a", isEnabled: false)]) == nil)
    }

    @Test func arrowsSkipDisabledItemsAndWrap() {
        let items = Self.items
        #expect(NavigationSelection.move(from: "home", step: .next, in: items) == "mouse")
        #expect(NavigationSelection.move(from: "mouse", step: .next, in: items) == "audio", "skips the disabled Keyboard")
        #expect(NavigationSelection.move(from: "audio", step: .next, in: items) == "home", "wraps to the first")
        #expect(NavigationSelection.move(from: "home", step: .previous, in: items) == "audio", "wraps to the last")
        #expect(NavigationSelection.move(from: "audio", step: .previous, in: items) == "mouse")
        #expect(NavigationSelection.move(from: "mouse", step: .first, in: items) == "home")
        #expect(NavigationSelection.move(from: "mouse", step: .last, in: items) == "audio")
        #expect(NavigationSelection.move(from: nil, step: .next, in: items) == "home")
        #expect(NavigationSelection.move(from: nil, step: .previous, in: items) == "audio")
        #expect(NavigationSelection.move(from: "home", step: .next, in: [Item]()) == nil)
    }

    @Test func arrowsMoveFocusButDoNotChoose() {
        // The move function only says where focus goes; choosing is a separate call (Return, Space or a click).
        var selection: String? = "home"
        let target = NavigationSelection.move(from: selection, step: .next, in: Self.items)
        #expect(target == "mouse" && selection == "home")
        if let chosen = NavigationSelection.choose(target!, selection: selection, in: Self.items) { selection = chosen }
        #expect(selection == "mouse")
    }

    @Test func choosingChangesTheSelectionOnlyForAnEnabledItemThatIsNotChosen() {
        #expect(NavigationSelection.choose("mouse", selection: "home", in: Self.items) == "mouse")
        #expect(NavigationSelection.choose("home", selection: "home", in: Self.items) == nil, "already chosen: no change")
        #expect(NavigationSelection.choose("keys", selection: "home", in: Self.items) == nil, "disabled")
        #expect(NavigationSelection.choose("nowhere", selection: "home", in: Self.items) == nil, "unknown")
        #expect(NavigationSelection.choose("home", selection: nil, in: Self.items) == "home")
    }

    @Test func indexFindsAnItem() {
        #expect(NavigationSelection.index(of: "audio", in: Self.items) == 3)
        #expect(NavigationSelection.index(of: nil, in: Self.items) == nil)
        #expect(NavigationSelection.index(of: "zzz", in: Self.items) == nil)
    }

    // MARK: Sections

    @Test func itemsGroupIntoRunsOfTheSameSection() {
        let items: [Item] = [
            Item(id: "a", title: "A", systemImage: "a"),
            Item(id: "b", title: "B", systemImage: "b"),
            Item(id: "c", title: "C", systemImage: "c", section: "Devices"),
            Item(id: "d", title: "D", systemImage: "d", section: "Devices"),
            Item(id: "e", title: "E", systemImage: "e", section: "Tools"),
            Item(id: "f", title: "F", systemImage: "f"),
        ]
        let sections = NavigationSelection.sections(of: items)
        #expect(sections.map(\.title) == [nil, "Devices", "Tools", nil])
        #expect(sections.map { $0.items.map(\.id) } == [["a", "b"], ["c", "d"], ["e"], ["f"]])
        #expect(NavigationSelection.sections(of: [Item]()).isEmpty)
        // Keyboard order follows the drawn order across sections.
        #expect(NavigationSelection.move(from: "b", step: .next, in: items) == "c")
    }

    // MARK: Badges and icons

    @Test func badgesDrawAndSpeakByTheirCount() {
        #expect(NavigationBadge.dot.text == nil && NavigationBadge.dot.isVisible && NavigationBadge.dot.spoken == "new activity")
        #expect(NavigationBadge.count(3).text == "3" && NavigationBadge.count(3).spoken == "3 new")
        #expect(NavigationBadge.count(999).text == "999")
        #expect(NavigationBadge.count(1000).text == "999+" && NavigationBadge.count(1000).spoken == "more than 999 new")
        #expect(!NavigationBadge.count(0).isVisible && NavigationBadge.count(0).text == nil && NavigationBadge.count(0).spoken == nil)
        #expect(!NavigationBadge.count(-2).isVisible)
        let item = Item(id: "x", title: "X", systemImage: "circle", badge: .count(4))
        #expect(NavigationSelection.spokenValue(of: item) == "4 new")
        #expect(NavigationSelection.spokenValue(of: Self.items[0]) == nil)
    }

    @Test func aChosenItemUsesItsSelectedIconWhenItHasOne() {
        let plain = Item(id: "a", title: "A", systemImage: "house")
        let filled = Item(id: "b", title: "B", systemImage: "house", selectedSystemImage: "house.fill")
        #expect(plain.icon(selected: true) == "house" && plain.icon(selected: false) == "house")
        #expect(filled.icon(selected: true) == "house.fill" && filled.icon(selected: false) == "house")
    }

    // MARK: Which form

    @Test func theRailShowsBelowExpandedAndTheDrawerFromIt() {
        #expect(MaterialNavigationLayout.forWidth(640) == .rail)
        #expect(MaterialNavigationLayout.forWidth(599) == .rail)
        #expect(MaterialNavigationLayout.forWidth(839.5) == .rail)
        #expect(MaterialNavigationLayout.forWidth(840) == .drawer)
        #expect(MaterialNavigationLayout.forWidth(1280) == .drawer)
        #expect(MaterialNavigationLayout.forWidth(0) == .rail)
    }

    // MARK: Official numbers

    @Test func railAndDrawerSizesAreTheOfficialOnes() {
        typealias M = MaterialNavigationMetrics
        #expect(M.railWidth == 96 && M.railNarrowWidth == 80 && M.railTopSpace == 44 && M.railItemGap == 4)
        #expect(M.railItemHeight == 64 && M.railItemVerticalSpace == 6)
        #expect(M.railIndicatorWidth == 56 && M.railIndicatorHeight == 32 && M.railIconLabelSpace == 4)
        #expect(M.railItemVerticalSpace * 2 + M.railIndicatorHeight + M.railIconLabelSpace + MaterialTextStyle.style(M.railLabelRole).lineHeight == M.railItemHeight)
        #expect(M.iconSize == 24 && M.smallBadgeSize == 6 && M.largeBadgeSize == 16)
        #expect(M.railLabelRole == .labelMedium && M.drawerLabelRole == .labelLarge && M.drawerHeadlineRole == .titleSmall)
        #expect(M.drawerWidth == 360 && M.drawerItemHeight == 56 && M.drawerItemInset == 12)
        #expect(M.drawerIndicatorWidth(drawerWidth: 360) == 336, "the official indicator width in the official drawer")
        #expect(M.drawerLeadingSpace == 16 && M.drawerTrailingSpace == 24 && M.drawerIconLabelSpace == 12)
        #expect(M.corner == .full)
    }

    @Test func theDrawerWidthFollowsTheRoomWithinItsLimits() {
        typealias M = MaterialNavigationMetrics
        #expect(M.drawerWidth(available: 2000) == 360)
        #expect(M.drawerWidth(available: 300) == 300)
        #expect(M.drawerWidth(available: 200) == 200, "never wider than the room")
        #expect(M.drawerIndicatorWidth(drawerWidth: 10) == 0)
    }

    @Test func everyTargetIsAtLeastFortyPoints() {
        typealias M = MaterialNavigationMetrics
        #expect(M.railItemHeight >= MaterialButtonMetrics.minimumHitTarget)
        #expect(M.railIndicatorWidth >= MaterialButtonMetrics.minimumHitTarget)
        #expect(M.drawerItemHeight >= MaterialButtonMetrics.minimumHitTarget)
    }

    @Test func itemColoursFollowTheTokens() {
        typealias M = MaterialNavigationMetrics
        let chosen = M.railColours(selected: true, interaction: .rest)
        #expect(chosen.indicator == .secondaryContainer && chosen.icon == .onSecondaryContainer && chosen.label == .secondary)
        #expect(M.railColours(selected: true, interaction: .hovered).label == .onSurface)
        let idle = M.railColours(selected: false, interaction: .rest)
        #expect(idle.indicator == nil && idle.icon == .onSurfaceVariant && idle.label == .onSurfaceVariant)
        #expect(M.railColours(selected: false, interaction: .pressed).label == .onSurface && M.railColours(selected: false, interaction: .focused).icon == .onSurface)
        let drawerChosen = M.drawerColours(selected: true, interaction: .hovered)
        #expect(drawerChosen.indicator == .secondaryContainer && drawerChosen.label == .onSecondaryContainer && drawerChosen.icon == .onSecondaryContainer)
        #expect(M.drawerColours(selected: false, interaction: .rest).label == .onSurfaceVariant)
        #expect(M.drawerColours(selected: false, interaction: .hovered).label == .onSurface)
    }
}
