import SwiftUI

/// The pets' card on the Home screen: each robot's status, how full the waste drawer is, and how much
/// litter and food are left (thin bars, as in the designs). Each device's name opens its own screen,
/// which has the rest of its readings and its controls.
struct PetsCard: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        let drawer = store.percentage(HouseConfig.litterRobotDrawer)
        let litter = store.percentage(HouseConfig.litterRobotLitterLevel)
        let litterLevel = litter.map(PetStatus.litterLevel)
        let food = store.percentage(HouseConfig.feederFood)
        let litterRobotStatus = store.isAvailable(HouseConfig.litterRobot)
            ? PetStatus.litterRobot(code: store.state(HouseConfig.litterRobotStatus)?.state)
            : .offline
        let feederStatus = PetStatus.feeder(isAvailable: store.isAvailable(HouseConfig.feederFood))

        VStack(alignment: .leading, spacing: 12) {
            NavigationLink { LitterRobotView() } label: { deviceHeader("Litter-Robot", status: litterRobotStatus) }
                .buttonStyle(.plain)
            level("Waste drawer", value: drawer, reading: drawer.map { "\(Int($0.rounded()))% full" },
                  // The drawer is the one reading where high is bad.
                  tint: drawerTint(drawer))
            ValueRow(key: "Litter", value: litterLevel?.title ?? "No reading",
                     valueColor: litterLevel.map { $0.title == "Optimal" ? Palette.text : Palette.warning } ?? Palette.secondary,
                     minHeight: 0)

            Rectangle().fill(Palette.divider).frame(height: 1)

            NavigationLink { FeederView() } label: { deviceHeader("Feeder", status: feederStatus) }
                .buttonStyle(.plain)
            level("Food", value: food, reading: food.map { "\(Int($0.rounded()))% left" },
                  tint: (food ?? 100) < AlertRules.foodLow ? Palette.warning : Palette.text)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .card(padding: EdgeInsets())
    }

    private func drawerTint(_ drawer: Double?) -> Color {
        guard let drawer else { return Palette.text }
        if drawer >= 100 { return Palette.alarm }
        return drawer >= AlertRules.drawerAlmostFull ? Palette.warning : Palette.text
    }

    /// The device's name, and its status on the right in the words Whisker uses.
    private func deviceHeader(_ name: String, status: DeviceStatus) -> some View {
        HStack {
            Text(name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.text)
            Spacer(minLength: 8)
            Text(status.title)
                .font(Typeface.key)
                .foregroundStyle(status.tint == .blue || status.tint == .gray ? Palette.secondary
                                 : status.tint == .red ? Palette.alarm : Palette.warning)
                .contentTransition(.opacity)
                .animation(.smooth, value: status)
            Chevron()
        }
        .lineLimit(1)
        .frame(minHeight: 32)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(status.title)
        .accessibilityHint("Opens its readings and controls")
    }

    /// A reading in words with a thin bar under it.
    private func level(_ title: String, value: Double?, reading: String?, tint: Color) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).font(Typeface.key).foregroundStyle(Palette.secondary)
                Spacer()
                Text(reading ?? "No reading")
                    .font(Typeface.value)
                    .foregroundStyle(tint)
                    .contentTransition(.numericText())
                    .animation(.smooth, value: reading)
            }
            LevelBar(fraction: (value ?? 0) / 100, tint: tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(reading ?? "No reading")
    }
}
