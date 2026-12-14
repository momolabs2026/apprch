import SwiftUI
import FirebaseAuth
import FirebaseFirestore

/// How a Home widget shows its task.
enum HomeWidgetStyle: String, Codable, CaseIterable, Identifiable {
    /// The blue Today card for a whole space (ring, "0 of N done", Appi). Not tied to one task.
    case summary
    case heatmap
    case today
    case lastDone
    case freshness
    case weekStrip
    case fillGoal
    case whoDidIt
    case statusCard

    var id: String { rawValue }

    /// The visualization-library view this style draws, if it's one of those.
    var viewKind: TaskViewKind? {
        switch self {
        case .heatmap: return .heatmap
        case .freshness: return .freshness
        case .weekStrip: return .weekStrip
        case .fillGoal: return .fillGoal
        case .whoDidIt: return .whoDidIt
        case .statusCard: return .statusCard
        case .summary, .today, .lastDone: return nil
        }
    }

    var title: String {
        if let viewKind, self != .heatmap { return viewKind.title }
        switch self {
        case .summary: return "Today summary"
        case .heatmap: return "Heatmap"
        case .today: return "Done today"
        case .lastDone: return "Last done"
        default: return ""
        }
    }

    var subtitle: String {
        if let viewKind, self != .heatmap { return viewKind.subtitle }
        switch self {
        case .summary: return "How many tasks are done today, with the streak"
        case .heatmap: return "Every day it was done over the last 16 weeks"
        case .today: return "Done today or not, with the streak"
        case .lastDone: return "Who did it last, and when"
        default: return ""
        }
    }

    var systemImage: String {
        if let viewKind, self != .heatmap { return viewKind.systemImage }
        switch self {
        case .summary: return "circle.dashed"
        case .heatmap: return "square.grid.3x3.fill"
        case .today: return "checkmark.circle"
        case .lastDone: return "clock"
        default: return "square"
        }
    }
}

/// One card on Home: a task from any space, shown in one style.
struct HomeWidget: Codable, Identifiable, Equatable {
    var id = UUID()
    let taskId: String
    let spaceId: String
    let style: HomeWidgetStyle
    /// Small, Medium or Large. Missing on layouts saved before sizes existed, which show as Medium.
    var size: WidgetSize? = nil

    var resolvedSize: WidgetSize { size ?? .medium }
}

/// Home's layout, saved on this device per signed-in person. No backend.
enum HomeWidgetStore {
    private static func key(_ uid: String?) -> String { "homeWidgets.\(uid ?? "signedOut")" }
    private static func migratedKey(_ uid: String?) -> String { "homeWidgets.allSpacesToday.\(uid ?? "signedOut")" }

    /// One time: the Solo Today card from the first layout becomes the all-tasks Today card.
    static func migrateSoloToday(_ widgets: [HomeWidget], soloId: String?, uid: String?) -> [HomeWidget] {
        guard !UserDefaults.standard.bool(forKey: migratedKey(uid)) else { return widgets }
        UserDefaults.standard.set(true, forKey: migratedKey(uid))
        guard let soloId,
              let index = widgets.firstIndex(where: { $0.style == .summary && $0.spaceId == soloId }) else { return widgets }
        var migrated = widgets
        migrated[index] = HomeWidget(taskId: "", spaceId: TodayCard.allSpaces, style: .summary)
        save(migrated, uid: uid)
        return migrated
    }

    /// nil means this person has never saved a layout, so Home gets its starter widgets.
    static func load(uid: String?) -> [HomeWidget]? {
        guard let data = UserDefaults.standard.data(forKey: key(uid)) else { return nil }
        return (try? JSONDecoder().decode([HomeWidget].self, from: data)) ?? []
    }

    static func save(_ widgets: [HomeWidget], uid: String?) {
        guard let data = try? JSONEncoder().encode(widgets) else { return }
        UserDefaults.standard.set(data, forKey: key(uid))
    }
}

/// The Home tab: a dashboard you build from your tasks in Solo and your groups.
struct HomeDashboardView: View {
    let spaces: [Space]
    @Binding var isEditing: Bool
    /// Tells Home's header whether there's anything to edit.
    @Binding var hasWidgets: Bool

    @State private var widgets: [HomeWidget] = []
    @State private var tasks: [String: Trigger] = [:]
    @State private var events: [String: [TriggerEvent]] = [:]
    @State private var members: [String: [SpaceMember]] = [:]
    @State private var hasLoaded = false
    @State private var showingAdd = false
    @State private var showingGallery = false
    @State private var dragging: UUID?
    @State private var liveResize: LiveResize?
    @State private var menuFor: UUID?
    /// A hold on a corner outside Edit Home: the size it started from.
    @State private var holdResizeStart: WidgetSize?

    private struct LiveResize: Equatable {
        let id: UUID
        let size: WidgetSize
    }
    @State private var editingWidget: HomeWidget?
    @State private var widgetPaywall: PlusFeature?
    @AppStorage(Streaks.showKey) private var showStreaks = true
    /// True until the first load decides whether to add the starter widgets.
    @State private var needsSeed = false

    private var uid: String? { Auth.auth().currentUser?.uid }

    /// Widgets whose task (or space, for summaries) still exists. Gone ones drop out once loaded.
    private var visible: [HomeWidget] {
        guard hasLoaded else { return widgets }
        return widgets.filter { widget in
            widget.style == .summary
                ? widget.spaceId == TodayCard.allSpaces || spaces.contains(where: { $0.id == widget.spaceId })
                : tasks[widget.taskId] != nil
        }
    }

    var body: some View {
        Group {
            if !hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                emptyState
            } else {
                playground
            }
        }
        .task(id: spaces.map(\.id)) {
            if let saved = HomeWidgetStore.load(uid: uid) {
                widgets = HomeWidgetStore.migrateSoloToday(saved, soloId: spaces.first(where: \.solo)?.id, uid: uid)
            } else {
                needsSeed = true
            }
            await load()
            if needsSeed {
                needsSeed = false
                widgets = starterWidgets()
                HomeWidgetStore.save(widgets, uid: uid)
                hasWidgets = !visible.isEmpty
            }
        }
        .onChange(of: widgets) { _, new in
            HomeWidgetStore.save(new, uid: uid)
            hasWidgets = !visible.isEmpty
        }
        .onChange(of: hasLoaded) { _, _ in
            // Forget widgets for deleted tasks.
            if widgets.count != visible.count { widgets = visible }
            hasWidgets = !visible.isEmpty
        }
        .sheet(isPresented: $showingAdd) {
            AddWidgetSheet(spaces: spaces, tasks: Array(tasks.values), hasHistory: { !(events[$0] ?? []).isEmpty }, render: { option, base, metrics in
                AnyView(preview(option, base: base, metrics: metrics))
            }) { widget in
                let taskWidgets = widgets.filter { $0.style != .summary }.count
                if widget.style != .summary
                    && !PlusRules.canAddTaskWidget(currentTaskWidgets: taskWidgets, userHasPlus: PlusStore.shared.isPlus) {
                    // Let the add sheet close first.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        widgetPaywall = .moreWidgets
                    }
                    return
                }
                widgets.append(widget)
            }
        }
        .sheet(item: $widgetPaywall) { reason in
            PaywallView(reason: reason)
        }
        .sheet(isPresented: $showingGallery) {
            WidgetSizeGallery()
        }
    }

    // MARK: Playground

    /// Widgets in a 2-column grid on the dot page. Long-press for the menu; Edit Home makes them jiggle.
    private var playground: some View {
        GeometryReader { geo in
            let metrics = PlaygroundMetrics(containerWidth: geo.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: metrics.step) {
                    if isEditing {
                        editBar
                            .frame(width: metrics.width)
                    }
                    ForEach(PlaygroundRow.pack(visible)) { row in
                        switch row {
                        case .pair(let first, let second):
                            HStack(spacing: metrics.step) {
                                tile(first, metrics: metrics)
                                if let second {
                                    tile(second, metrics: metrics)
                                } else {
                                    Color.clear.frame(width: metrics.column, height: metrics.column)
                                }
                            }
                        case .full(let widget):
                            tile(widget, metrics: metrics)
                        }
                    }
                    // A widget growing mid-resize draws past its row instead of widening the page,
                    // so the header and other rows stay put.
                    .frame(width: metrics.width, alignment: .leading)
                    if !isEditing {
                        addButton
                    }
                }
                .padding(.horizontal, metrics.inset)
                .padding(.vertical, metrics.step)
                .animation(.smooth(duration: 0.3), value: visible)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .refreshable { await load() }
            // A resize drag owns the finger; the page holds still under it.
            .scrollDisabled(liveResize != nil)
        }
        .sheet(item: $editingWidget) { widget in
            if let task = tasks[widget.taskId], widget.style != .summary {
                WidgetGallerySheet(
                    title: "\(task.icon) \(task.name)",
                    options: WidgetOption.options(for: task, isSolo: spaces.first { $0.id == widget.spaceId }?.solo ?? true),
                    initial: WidgetOption(style: widget.style, size: widget.resolvedSize),
                    sample: (events[widget.taskId] ?? []).isEmpty,
                    actionTitle: "Save",
                    render: { option, metrics in AnyView(preview(option, base: widget, metrics: metrics)) }
                ) { option in
                    update(widget) { $0 = HomeWidget(id: $0.id, taskId: $0.taskId, spaceId: $0.spaceId, style: option.style, size: option.size) }
                }
            } else {
                WidgetGallerySheet(
                    title: "Today",
                    options: WidgetOption.summaryOptions,
                    initial: WidgetOption(style: .summary, size: widget.resolvedSize),
                    actionTitle: "Save",
                    render: { option, metrics in AnyView(preview(option, base: widget, metrics: metrics)) }
                ) { option in
                    update(widget) { $0.size = option.size }
                }
            }
        }
    }

    /// One widget drawn for a gallery page, at its true size.
    @ViewBuilder func preview(_ option: WidgetOption, base: HomeWidget, metrics: PlaygroundMetrics) -> some View {
        let widget = HomeWidget(taskId: base.taskId, spaceId: base.spaceId, style: option.style, size: option.size)
        let frame = metrics.size(for: option.size)
        if option.style == .summary {
            sizedSummary(widget, frame: frame)
        } else if let task = tasks[base.taskId] {
            if (events[base.taskId] ?? []).isEmpty, let kind = option.style.viewKind {
                // No history yet: show what it will look like with sample data, labelled as such.
                let sample = PreviewSample.make(
                    kind: kind, name: task.name, icon: task.icon,
                    accentHex: task.accentColorHex ?? "#3D74D9",
                    intervalDays: task.intervalDays ?? TaskSchedule.defaultIntervalDays,
                    toleranceDays: task.toleranceDays ?? 0,
                    dailyTarget: task.dailyTarget ?? 8,
                    // A fixed moment, so every render draws the same sample (no layout churn).
                    now: Calendar.current.dateInterval(of: .hour, for: Date())?.start ?? Date()
                )
                PlaygroundCard(size: option.size, frame: frame, icon: task.icon, title: task.name,
                               subtitle: spaces.first { $0.id == base.spaceId }?.title) {
                    SizedTaskVisual(kind: kind, size: option.size, trigger: sample.trigger,
                                    events: sample.events, names: sample.names, myUid: PreviewSample.me)
                }
            } else {
                sizedCard(widget, task: task, frame: frame)
            }
        }
    }

    private var editBar: some View {
        HStack(spacing: 12) {
            Button {
                showingAdd = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 40, height: 40)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel("Add widget")
            Spacer()
            Button {
                showingGallery = true
            } label: {
                Label("Preview all sizes", systemImage: "square.grid.2x2")
                    .font(ApprchFont.subhead(.semibold))
            }
        }
        .foregroundStyle(ApprchTheme.accent)
        .buttonStyle(.plain)
    }

    private func tile(_ saved: HomeWidget, metrics: PlaygroundMetrics) -> some View {
        // The hold lives outside the edit/normal switch, so entering Edit Home mid-touch keeps it going.
        tileBody(saved, metrics: metrics)
            .gesture(HoldToEdit(
                enabled: !isEditing,
                size: metrics.size(for: saved.resolvedSize),
                onBegin: { inCorner in
                    withAnimation(.smooth) { isEditing = true }
                    holdResizeStart = inCorner ? saved.resolvedSize : nil
                },
                onMove: { change in
                    guard let start = holdResizeStart else { return }
                    let base = metrics.size(for: start)
                    let current = liveResize?.id == saved.id ? liveResize!.size : saved.resolvedSize
                    let next = ResizeHandle.snap(width: base.width + change.width, height: base.height + change.height,
                                                 current: current, metrics: metrics)
                    if next != current {
                        withAnimation(.spring(duration: 0.25, bounce: 0.15)) {
                            liveResize = LiveResize(id: saved.id, size: next)
                        }
                    }
                },
                onEnd: {
                    if let live = liveResize, live.id == saved.id { resize(saved, to: live.size) }
                    liveResize = nil
                    holdResizeStart = nil
                }
            ))
    }

    @ViewBuilder private func tileBody(_ saved: HomeWidget, metrics: PlaygroundMetrics) -> some View {
        // Mid-resize the widget shows its new size in place; the rows re-pack on release,
        // so the corner under your finger never disappears during the drag.
        let widget = liveResize.flatMap { $0.id == saved.id ? { var copy = saved; copy.size = $0.size; return copy }($0) : nil } ?? saved
        let frame = metrics.size(for: widget.resolvedSize)
        let content = Group {
            if widget.style == .summary {
                sizedSummary(widget, frame: frame)
            } else if let task = tasks[widget.taskId] {
                sizedCard(widget, task: task, frame: frame)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .allowsHitTesting(!isEditing)

        if isEditing {
            content
                .modifier(Jiggle(on: true, seed: widget.id.hashValue))
                .overlay {
                    // Tap a wiggling widget for its sizes and options.
                    Color.clear
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .onTapGesture { menuFor = saved.id }
                        .popover(isPresented: Binding(
                            get: { menuFor == saved.id },
                            set: { if !$0 { menuFor = nil } }
                        )) {
                            widgetMenu(saved)
                        }
                        .accessibilityElement()
                        .accessibilityLabel("Widget options")
                        .accessibilityAddTraits(.isButton)
                }
                .overlay(alignment: .topLeading) {
                    Button {
                        withAnimation(.smooth) { widgets.removeAll { $0.id == widget.id } }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(ApprchTheme.ink)
                            .frame(width: 26, height: 26)
                            .background(.regularMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(.black.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .offset(x: -9, y: -9)
                    .accessibilityLabel("Remove widget")
                }
                .overlay {
                    ResizeHandle(
                        size: widget.resolvedSize,
                        metrics: metrics,
                        onLive: { size in
                            withAnimation(.spring(duration: 0.25, bounce: 0.15)) {
                                liveResize = LiveResize(id: saved.id, size: size)
                            }
                        },
                        onRelease: {
                            if let live = liveResize, live.id == saved.id {
                                resize(saved, to: live.size)
                            }
                            liveResize = nil
                        }
                    ) { size in
                        resize(saved, to: size)
                    }
                }
                .opacity(dragging == widget.id ? 0.35 : 1)
                .draggable(widget.id.uuidString) {
                    content
                        .frame(width: frame.width * 0.6, height: frame.height * 0.6)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .onAppear { dragging = widget.id }
                }
                .dropDestination(for: String.self) { _, _ in
                    dragging = nil
                    return true
                } isTargeted: { targeted in
                    // Neighbours make room as the dragged widget passes over them.
                    guard targeted, let moving = dragging, moving != widget.id,
                          let from = widgets.firstIndex(where: { $0.id == moving }),
                          let to = widgets.firstIndex(where: { $0.id == widget.id }) else { return }
                    withAnimation(.smooth(duration: 0.25)) {
                        let item = widgets.remove(at: from)
                        widgets.insert(item, at: to)
                    }
                }
        } else {
            content
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityAction(named: "Edit Home") { withAnimation { isEditing = true } }
        }
    }

    /// Tapping a wiggling widget: its sizes, Edit Widget and Remove.
    private func widgetMenu(_ widget: HomeWidget) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(WidgetSize.allCases) { size in
                    let selected = widget.resolvedSize == size
                    Button {
                        resize(widget, to: size)
                        menuFor = nil
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: size.symbol(selected: selected))
                                .font(.system(size: 20, weight: .medium))
                            Text(size.title).font(ApprchFont.caption(.semibold))
                        }
                        .foregroundStyle(selected ? ApprchTheme.accent : ApprchTheme.ink)
                        .frame(width: 72, height: 58)
                        .background(selected ? ApprchTheme.accent.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(10)
            Divider()
            Button {
                menuFor = nil
                afterMenuCloses { editingWidget = widget }
            } label: {
                Label("Edit Widget", systemImage: "info.circle")
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(ApprchTheme.ink)
            Divider()
            Button(role: .destructive) {
                menuFor = nil
                withAnimation(.smooth) { widgets.removeAll { $0.id == widget.id } }
            } label: {
                Label("Remove Widget", systemImage: "minus.circle")
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.red)
        }
        .font(ApprchFont.body())
        .frame(width: 252)
        .presentationCompactAdaptation(.popover)
    }

    /// Changes that swap out the pressed widget wait until the menu has finished closing,
    /// or the menu's dismissal swallows them.
    private func afterMenuCloses(_ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            action()
        }
    }

    private func resize(_ widget: HomeWidget, to size: WidgetSize) {
        update(widget) { $0.size = size }
    }

    private func update(_ widget: HomeWidget, _ change: (inout HomeWidget) -> Void) {
        guard let index = widgets.firstIndex(where: { $0.id == widget.id }) else { return }
        var copy = widgets[index]
        change(&copy)
        guard copy != widgets[index] else { return }
        withAnimation(.smooth(duration: 0.3)) { widgets[index] = copy }
    }

    private func sizedSummary(_ widget: HomeWidget, frame: CGSize) -> some View {
        let everything = widget.spaceId == TodayCard.allSpaces
        let spaceTasks = tasks.values.filter { everything || $0.groupId == widget.spaceId }
        let spaceEvents = spaceTasks.flatMap { events[$0.id ?? ""] ?? [] }
        let spaceName = spaces.first(where: { $0.id == widget.spaceId })?.title
        return SizedTodaySummary(
            size: widget.resolvedSize,
            frame: frame,
            title: everything ? "Today" : "Today · \(spaceName ?? "")",
            spaceId: widget.spaceId,
            tasks: Array(spaceTasks),
            streak: TaskDays(events: spaceEvents).streak()
        )
    }

    private func sizedCard(_ widget: HomeWidget, task: Trigger, frame: CGSize) -> some View {
        let space = spaces.first(where: { $0.id == widget.spaceId })
        let kind: TaskViewKind
        switch widget.style {
        case .today: kind = .statusCard
        case .lastDone: kind = .whoDidIt
        default: kind = widget.style.viewKind ?? .heatmap
        }
        let names = Dictionary(
            (members[widget.spaceId] ?? []).map { ($0.id, $0.firstName) },
            uniquingKeysWith: { first, _ in first }
        )
        return PlaygroundCard(size: widget.resolvedSize, frame: frame, icon: task.icon, title: task.name, subtitle: space?.title) {
            SizedTaskVisual(
                kind: kind,
                size: widget.resolvedSize,
                trigger: task,
                events: events[widget.taskId] ?? [],
                names: names,
                myUid: uid,
                onAdd: task.isCounted ? { countUp(task) } : nil
            )
        }
        .accessibilityElement(children: .contain)
    }

    private func countUp(_ task: Trigger) {
        guard let id = task.id else { return }
        Task {
            if let result = try? await EventStore.log(triggerId: id, groupId: task.groupId, countUp: true), result == .logged {
                CelebrationChime.shared.play()
            }
            await load()
        }
    }

    private var feed: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForEach(visible) { widget in
                    if widget.style == .summary {
                        summaryCard(widget)
                    } else if let task = tasks[widget.taskId] {
                        card(widget, task: task)
                    }
                }
                addButton
                    .padding(.top, 8)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .refreshable { await load() }
    }

    private var list: some View {
        List {
            ForEach(visible) { widget in
                if widget.style == .summary {
                    summaryCard(widget)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else if let task = tasks[widget.taskId] {
                    card(widget, task: task)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .onMove { from, to in
                var reordered = visible
                reordered.move(fromOffsets: from, toOffset: to)
                widgets = reordered
            }
            .onDelete { offsets in
                var trimmed = visible
                trimmed.remove(atOffsets: offsets)
                widgets = trimmed
            }

            if !isEditing {
                addButton
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 24, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(isEditing ? .active : .inactive))
        .refreshable { await load() }
        .animation(.default, value: isEditing)
    }

    private var addButton: some View {
        Button {
            showingAdd = true
        } label: {
            Label("Add widget", systemImage: "plus")
                .font(ApprchFont.subhead(.semibold))
                .foregroundStyle(ApprchTheme.accent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(ApprchTheme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                )
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 40))
                .foregroundStyle(ApprchTheme.accent)
            Text("Build your home")
                .font(ApprchFont.title2())
                .foregroundStyle(ApprchTheme.ink)
            Text("Add the tasks you check most, from Solo or any group.")
                .font(ApprchFont.subhead())
                .foregroundStyle(ApprchTheme.inkSecondary)
                .multilineTextAlignment(.center)
            Button {
                showingAdd = true
            } label: {
                Label("Add widget", systemImage: "plus")
                    .font(ApprchFont.body(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .frame(minHeight: 52)
                    .background(ApprchTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Cards

    @ViewBuilder private func card(_ widget: HomeWidget, task: Trigger) -> some View {
        let space = spaces.first(where: { $0.id == widget.spaceId })
        let taskEvents = events[widget.taskId] ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(task.icon)
                    .font(.system(size: 20))
                Text(task.name)
                    .font(ApprchFont.subhead(.semibold))
                    .foregroundStyle(ApprchTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(space?.title ?? "")
                    .font(ApprchFont.caption(.semibold))
                    .foregroundStyle(ApprchTheme.inkSecondary)
                    .lineLimit(1)
            }

            switch widget.style {
            case .heatmap, .freshness, .weekStrip, .fillGoal, .whoDidIt, .statusCard:
                TaskVisualView(
                    kind: widget.style.viewKind ?? .heatmap,
                    trigger: task,
                    events: taskEvents,
                    names: Dictionary(
                        (members[widget.spaceId] ?? []).map { ($0.id, $0.firstName) },
                        uniquingKeysWith: { first, _ in first }
                    ),
                    myUid: uid
                )
            case .today:
                todayBody(task: task, events: taskEvents)
            case .lastDone:
                lastDoneBody(task: task, spaceId: widget.spaceId)
            case .summary:
                EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ApprchTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func todayBody(task: Trigger, events: [TriggerEvent]) -> some View {
        let done = task.isCompletedToday
        let streak = TaskDays(events: events).streak(for: task.id)
        return HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(done ? task.accent : ApprchTheme.inkSecondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(done ? "Done today" : "Not yet today")
                    .font(ApprchFont.headline())
                    .foregroundStyle(ApprchTheme.ink)
                if showStreaks {
                    Text(streak == 1 ? "1 day streak" : "\(streak) day streak")
                        .font(ApprchFont.footnote())
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
        }
    }

    private func lastDoneBody(task: Trigger, spaceId: String) -> some View {
        let text: String
        if let last = task.lastLoggedAt?.dateValue() {
            let who: String
            if task.lastLoggedByUid == uid {
                who = "You"
            } else {
                who = task.lastLoggedByUid.flatMap { id in members[spaceId]?.first(where: { $0.id == id })?.firstName } ?? "Someone"
            }
            text = "\(who) · \(ActivityView.relative(last))"
        } else {
            text = "Not done yet"
        }
        return HStack(spacing: 12) {
            Image(systemName: "clock.fill")
                .font(.system(size: 22))
                .foregroundStyle(task.accent)
                .frame(width: 40, height: 40)
                .background(task.accent.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Last done")
                    .font(ApprchFont.footnote())
                    .foregroundStyle(ApprchTheme.inkSecondary)
                Text(text)
                    .font(ApprchFont.headline())
                    .foregroundStyle(ApprchTheme.ink)
            }
        }
    }

    /// The blue Today card for a space, with the space's name above it.
    /// The blue Today card: every task by default, or one space's ("Today · The Momo Family").
    /// A group task counts as done if anyone in the group did it.
    private func summaryCard(_ widget: HomeWidget) -> some View {
        let everything = widget.spaceId == TodayCard.allSpaces
        let spaceTasks = tasks.values.filter { everything || $0.groupId == widget.spaceId }
        let spaceEvents = spaceTasks.flatMap { events[$0.id ?? ""] ?? [] }
        let spaceName = spaces.first(where: { $0.id == widget.spaceId })?.title
        return TodayCard(
            spaceId: widget.spaceId,
            done: spaceTasks.filter(\.isCompletedToday).count,
            total: spaceTasks.count,
            streak: TaskDays(events: spaceEvents).streak(),
            title: everything ? "Today" : "Today · \(spaceName ?? "")"
        )
    }

    /// What Home starts with, so nothing that used to be on Solo goes missing:
    /// Solo's Today card, then the heatmap for the first Solo task.
    private func starterWidgets() -> [HomeWidget] {
        guard let solo = spaces.first(where: \.solo) else { return [] }
        var starters = [HomeWidget(taskId: "", spaceId: TodayCard.allSpaces, style: .summary)]
        let soloTasks = tasks.values.filter { $0.groupId == solo.id }
        let first = soloTasks.max { lhs, rhs in
            (lhs.lastLoggedAt?.dateValue() ?? .distantPast) < (rhs.lastLoggedAt?.dateValue() ?? .distantPast)
        }
        if let id = first?.id {
            starters.append(HomeWidget(taskId: id, spaceId: solo.id, style: .heatmap))
        }
        return starters
    }

    // MARK: Loading

    private func load() async {
        let db = Firestore.firestore()
        var newTasks: [String: Trigger] = [:]
        var newEvents: [String: [TriggerEvent]] = [:]
        var newMembers: [String: [SpaceMember]] = [:]

        for space in spaces {
            async let taskDocs = try? db.collection("tasks").whereField("groupId", isEqualTo: space.id).getDocuments()
            async let eventDocs = try? db.collection("events").whereField("groupId", isEqualTo: space.id).limit(to: 3000).getDocuments()
            let spaceMembers: [SpaceMember] = space.solo ? [] : ((try? await GroupStore.members(in: space.id)) ?? [])
            for doc in (await taskDocs)?.documents ?? [] {
                if let task = try? doc.data(as: Trigger.self), let id = task.id { newTasks[id] = task }
            }
            for doc in (await eventDocs)?.documents ?? [] {
                if let event = try? doc.data(as: TriggerEvent.self) { newEvents[event.taskId, default: []].append(event) }
            }
            newMembers[space.id] = spaceMembers
        }

        tasks = newTasks
        events = newEvents
        members = newMembers
        hasLoaded = true
    }
}

/// Pick a task (grouped by space), then swipe through its widgets like iOS's widget gallery.
private struct AddWidgetSheet: View {
    let spaces: [Space]
    let tasks: [Trigger]
    /// Tasks without logs preview with sample data, and the caption says so.
    let hasHistory: (String) -> Bool
    let render: (WidgetOption, HomeWidget, PlaygroundMetrics) -> AnyView
    let onAdd: (HomeWidget) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Everything") {
                    summaryLink(spaceId: TodayCard.allSpaces, title: "Today · all tasks")
                }
                ForEach(spaces) { space in
                    let spaceTasks = tasks.filter { $0.groupId == space.id }.sorted { $0.name < $1.name }
                    Section(space.title) {
                        summaryLink(spaceId: space.id, title: "Today · \(space.title)")
                        ForEach(spaceTasks) { task in
                            NavigationLink {
                                gallery(task: task, space: space)
                            } label: {
                                Text("\(task.icon)  \(task.name)")
                                    .font(ApprchFont.body())
                            }
                        }
                    }
                }
                if tasks.isEmpty {
                    Text("Create a task in Solo or a group first.")
                        .foregroundStyle(ApprchTheme.inkSecondary)
                }
            }
            .navigationTitle("Add widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func summaryLink(spaceId: String, title: String) -> some View {
        NavigationLink {
            let base = HomeWidget(taskId: "", spaceId: spaceId, style: .summary)
            WidgetGalleryPages(
                title: title,
                options: WidgetOption.summaryOptions,
                initial: nil,
                actionTitle: "Add Widget",
                render: { option, metrics in render(option, base, metrics) }
            ) { option in
                onAdd(HomeWidget(taskId: "", spaceId: spaceId, style: .summary, size: option.size))
                dismiss()
            }
        } label: {
            Label(title, systemImage: HomeWidgetStyle.summary.systemImage)
                .font(ApprchFont.body())
        }
    }

    private func gallery(task: Trigger, space: Space) -> some View {
        let base = HomeWidget(taskId: task.id ?? "", spaceId: space.id, style: .heatmap)
        return WidgetGalleryPages(
            title: "\(task.icon) \(task.name)",
            options: WidgetOption.options(for: task, isSolo: space.solo),
            initial: nil,
            sample: !hasHistory(task.id ?? ""),
            actionTitle: "Add Widget",
            render: { option, metrics in render(option, base, metrics) }
        ) { option in
            if let id = task.id {
                onAdd(HomeWidget(taskId: id, spaceId: space.id, style: option.style, size: option.size))
            }
            dismiss()
        }
    }
}
