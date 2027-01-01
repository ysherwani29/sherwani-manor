import SwiftUI

struct SecurityView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.screenLayout) private var layout
    @Environment(\.hinge) private var hinge
    @State private var unlockFailed = false
    /// How this phone confirms it is you: the Unlock button says so.
    @State private var biometry = Biometry.current
    /// The front door camera's events, listed beside it when open.
    @State private var recent: [ActivityItem] = []

    private var issues: [String] {
        var list: [String] = []
        if store.isFrontDoorOpen == true { list.append("Front door is open") }
        if !store.isFrontDoorLocked { list.append("Front door is unlocked") }
        let openShades = HouseConfig.shades.filter { store.reading($0).isOpen }.count
        if openShades > 0 { list.append(openShades == 1 ? "1 shade open" : "\(openShades) shades open") }
        let wasted = HouseConfig.lights.filter { room, light in store.isOn(light) && !store.isOccupied(room) }.count
        if wasted > 0 { list.append("\(wasted) lights on in empty rooms") }
        // The alarm's doors and windows, bar the front door, which the lock's own sensor covers above.
        let open = store.openAlarmZones.filter { $0.entityId != HouseConfig.alarmFrontDoor }
        if !open.isEmpty {
            list.append(open.count == 1 ? "\(open[0].name) is open" : AlarmRules.openSummary(open))
        }
        for zone in store.wetAlarmZones { list.append("Water detected: \(zone.name)") }
        return list
    }

    var body: some View {
        Group {
            if layout == .wide {
                // The iPhone Duo open, or an iPad: the alarm and the front door left of the fold; the
                // cameras, the detectors, what happened and the House Check right of it.
                FoldSplit {
                    FoldPanel {
                        AlarmSection()
                        frontDoorSection
                    }
                } second: {
                    FoldPanel {
                        cameras
                        detectors
                        houseCheck
                        SectionHeading(title: "Recent")
                        CameraEventList(items: recent)
                    }
                }
                .task(id: store.connection) { await loadRecent() }
            } else if layout == .tall {
                // An iPad held upright: the same two groups as columns of one scroll.
                ScrollView {
                    TwoColumns {
                        AlarmSection()
                        frontDoorSection
                        houseCheck
                    } second: {
                        cameras
                        detectors
                        SectionHeading(title: "Recent")
                        CameraEventList(items: recent)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
                .task(id: store.connection) { await loadRecent() }
            } else if layout == .table {
                // The iPhone Duo half open on a table: the alarm and the detectors above the fold, to
                // read from across the room; the door, the cameras and the House Check below it.
                FoldSplit(axis: .vertical) {
                    FoldPanel {
                        AlarmSection()
                        detectors
                    }
                } second: {
                    FoldPanel {
                        frontDoorSection
                        cameras
                        houseCheck
                    }
                }
            } else {
                // The alarm first, then the cameras, the detectors, the front door and the House Check.
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        AlarmSection()
                        cameras
                        detectors
                        frontDoorSection
                        houseCheck
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            }
        }
        .screenBackground()
        .navigationTitle("Security")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Front door not unlocked", isPresented: $unlockFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(biometry.failureMessage)
        }
    }

    private func loadRecent() async {
        if let camera = HouseConfig.cameras.first { recent = await store.recentCameraEvents(camera, limit: 4) }
    }

    /// Bigger pictures on an iPad, near the cameras' own shape.
    private var cameraHeight: CGFloat {
        guard hinge == .none else { return 104 }
        switch layout {
        case .wide: return 164
        case .tall: return 200
        default: return 104
        }
    }

    @ViewBuilder private var frontDoorSection: some View {
        Text("Front Door").font(Typeface.section).foregroundStyle(Palette.text)
            .accessibilityAddTraits(.isHeader)
        frontDoor
    }

    /// Smoke, CO and Heat under their own heading, like Cameras and Front Door.
    @ViewBuilder private var detectors: some View {
        SectionHeading(title: "Smoke, CO and Heat")
        DetectorTiles()
    }

    @ViewBuilder private var cameras: some View {
        SectionHeading(title: "Cameras")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: layout == .tall ? 1 : 2), spacing: 10) {
            ForEach(HouseConfig.cameras, id: \.self) { camera in
                let name = HouseConfig.cameraNames[camera] ?? store.state(camera)?.friendlyName ?? camera
                NavigationLink {
                    CameraLiveView(entityId: camera, name: name)
                } label: {
                    CameraTile(entityId: camera, name: name, height: cameraHeight)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var houseCheck: some View {
        SectionHeading(title: "House Check")
        if issues.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle").font(.system(size: 18)).foregroundStyle(Palette.good)
                Text("All set").font(Typeface.title).foregroundStyle(Palette.text)
            }
            .frame(minHeight: 52)
            .card()
            .accessibilityElement(children: .combine)
        } else {
            CardRows {
                ForEach(issues, id: \.self) { issue in
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 18)).foregroundStyle(Palette.warning)
                        Text(issue).font(Typeface.title).foregroundStyle(Palette.text)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var frontDoor: some View {
        VStack(alignment: .leading, spacing: 14) {
            FrontDoorPills()

            if let note = store.silentLockNote {
                Label(note, systemImage: "lock.slash")
                    .font(Typeface.footnote)
                    .foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.isFrontDoorLocked {
                // Unlocking always asks for Face ID or Touch ID (or the passcode) first.
                Button {
                    Task { unlockFailed = !(await store.unlockFrontDoor()) }
                } label: {
                    Label(biometry.unlockTitle, systemImage: biometry.systemImage)
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Button { store.lockFrontDoor() } label: {
                    Label("Lock", systemImage: "lock")
                }
                .buttonStyle(PrimaryButtonStyle())
                // Locking with the door open would throw the bolt into thin air.
                .disabled(store.isFrontDoorOpen == true)
                if store.isFrontDoorOpen == true {
                    Text("Close the door before locking it.")
                        .font(Typeface.footnote)
                        .foregroundStyle(Palette.secondary)
                }
            }

            VStack(spacing: 0) {
                Rectangle().fill(Palette.divider).frame(height: 1)
                ValueRow(key: "Last operated by", value: lastOperatedBy)
                Rectangle().fill(Palette.divider).frame(height: 1)
                ValueRow(key: "Lock battery", value: battery)
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 4)
        .card()
    }

    private var lastOperatedBy: String {
        guard let name = store.state(HouseConfig.frontDoorOperator)?.state,
              !["unknown", "unavailable", ""].contains(name) else { return "No reading" }
        return name
    }

    private var battery: String {
        guard let text = store.reading(HouseConfig.frontDoorBattery)?.state, let value = Double(text) else { return "No reading" }
        return "\(Int(value.rounded()))%"
    }
}

/// A camera's tile: a still from the last hour, cropped to fill it, and the camera's name.
///
/// With no still that recent, opening the Security screen takes one: the tile runs the camera's live
/// stream out of sight just long enough to keep a frame, then shows it.
struct CameraTile: View {
    @Environment(HomeStore.self) private var store
    let entityId: String
    let name: String
    /// The picture's height; Home on a short screen shows a taller tile.
    var height: CGFloat = 104
    /// True while the live stream is running, out of sight, to take a photo.
    @State private var isTakingPhoto = false
    @State private var phase: CameraPhase = .connecting
    @State private var aspect: CGFloat = 16.0 / 9.0
    /// When the tile last came on screen, which is the "now" a still's age is measured from.
    @State private var shownAt = Date()

    /// How long to wait for a photo before leaving the placeholder up.
    private static let photoTimeout: Duration = .seconds(20)

    var body: some View {
        let still = store.recentCameraStill(entityId, now: shownAt)
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Palette.tile
                if store.isDemo {
                    DemoCameraFeed(name: name)
                } else if let still {
                    // As an overlay, so a picture wider or taller than the tile is cropped, not laid out at its own size.
                    Color.clear.overlay { Image(uiImage: still.image).resizable().scaledToFill() }
                } else {
                    if isTakingPhoto {
                        // In the tile, so the web view draws, but covered until there is a picture to show.
                        CameraStreamView(entityId: entityId, isMuted: true, phase: $phase, aspect: $aspect, onStill: { image in
                            guard store.keepCameraStill(image, for: entityId) else { return false }
                            shownAt = Date()
                            isTakingPhoto = false
                            return true
                        })
                        .allowsHitTesting(false)
                        Palette.tile
                    }
                    VStack(spacing: 8) {
                        if isTakingPhoto { ProgressView().tint(Palette.secondary) }
                        Text(isTakingPhoto ? "Taking a photo…" : "Live view")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.secondary)
                    }
                }
            }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottomLeading) {
                if let still, !store.isDemo {
                    Text(CameraStill.ageText(still.date, now: shownAt))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: .capsule)
                        .padding(8)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border, lineWidth: 1))

            HStack(spacing: 6) {
                Image(systemName: "video").font(.system(size: 13)).foregroundStyle(Palette.secondary)
                Text(name).font(Typeface.title).foregroundStyle(Palette.text)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(still.map { "\(name) camera, photo from \(CameraStill.ageText($0.date, now: shownAt).lowercased())" } ?? "\(name) camera")
        .accessibilityHint("Opens the live view")
        // Runs each time the Security screen comes on screen, and again when the connection changes.
        .task(id: store.connection) {
            shownAt = Date()
            guard store.connection == .connected, store.recentCameraStill(entityId) == nil else { return }
            phase = .connecting
            isTakingPhoto = true
            // Leaving the screen cancels this wait, which also ends the stream.
            try? await Task.sleep(for: Self.photoTimeout)
            isTakingPhoto = false
        }
        .onChange(of: phase) { _, phase in
            if case .failed = phase { isTakingPhoto = false }
        }
    }
}
