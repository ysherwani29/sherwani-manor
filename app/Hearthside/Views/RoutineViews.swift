import SwiftUI

/// Every routine, with when it last ran and a button to run it. Edit chooses which show on Home.
struct RoutinesView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @AppStorage(Routines.hiddenKey) private var hiddenOnHome = ""
    @State private var editing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Routines.sections, id: \.title) { section in
                    group(section.title, section.scenes)
                }
                footnote(editing
                         ? "Ticked routines show on Home when they can run. The others stay here."
                         : "Routines run in Home Assistant. Those not set up there yet are greyed out here and left off Home. The alarm's run in the app, and Disarm asks for \(Biometry.current.name.map { "\($0) or " } ?? "")your code. Home shows Arm while the alarm is off and Disarm while it is on. Edit chooses which show on Home.")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
            .animation(.default, value: editing)
        }
        .screenBackground()
        .navigationTitle("Routines")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editing ? "Done" : "Edit") { editing.toggle() }
                    .fontWeight(editing ? .semibold : .regular)
                    .accessibilityHint(editing ? "" : "Choose which routines show on Home")
            }
        }
        .sensoryFeedback(.success, trigger: store.lastActivatedScene)
        .sensoryFeedback(.selection, trigger: hiddenOnHome)
    }

    @ViewBuilder private func group(_ title: String, _ scenes: [HomeScene]) -> some View {
        if !scenes.isEmpty {
            let hidden = Routines.hidden(from: hiddenOnHome)
            let shown = scenes.filter { !hidden.contains($0.id) }.count
            SectionHeading(title: title, note: "\(shown) of \(scenes.count) on Home", small: true)
            CardRows {
                ForEach(scenes) { scene in
                    if editing {
                        choiceRow(scene, onHome: !hidden.contains(scene.id))
                    } else {
                        runRow(scene)
                    }
                }
            }
        }
    }

    private func runRow(_ scene: HomeScene) -> some View {
        let available = Routines.canRun(scene, alarm: store.alarm, isAvailable: store.isAvailable)
        // Under the Blinds heading, "Open Office" says enough.
        return HStack(spacing: 12) {
            IconBadge { RoutineIcon(scene: scene, height: 16) }
            InfoRow(title: scene.buttonTitle, subtitle: detail(scene),
                    titleColor: available ? Palette.text : Palette.secondary, minHeight: 60) {
                Button {
                    if let alarm = scene.alarm { router.run(alarm) } else { store.activate(scene) }
                } label: { Image(systemName: "play.fill") }
                    .buttonStyle(RoundButtonStyle())
                    .opacity(available ? 1 : 0.4)
                    .disabled(!available)
                    .accessibilityLabel("Run \(scene.name)")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func choiceRow(_ scene: HomeScene, onHome: Bool) -> some View {
        Button { hiddenOnHome = Routines.toggling(scene.id, in: hiddenOnHome) } label: {
            HStack(spacing: 12) {
                IconBadge { RoutineIcon(scene: scene, height: 16) }
                InfoRow(title: scene.buttonTitle, minHeight: 60) {
                    Image(systemName: onHome ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(onHome ? Palette.text : Palette.border)
                        .frame(width: 44, height: 44)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(onHome ? "On Home" : "Not on Home")
        .accessibilityAddTraits(onHome ? .isSelected : [])
        .accessibilityHint(onHome ? "Takes it off Home" : "Shows it on Home")
    }

    private func detail(_ scene: HomeScene) -> String {
        if let alarm = scene.alarm {
            return alarm.detail(status: store.alarm, open: store.openAlarmZones,
                                since: store.alarmChanged.map { shortTime($0) }, biometry: Biometry.current.name)
        }
        guard store.isAvailable(scene.id) else { return "Not set up in Home Assistant yet" }
        guard let ran = store.lastRun(scene) else { return "Not run yet" }
        return "Last run \(shortTime(ran))"
    }
}
