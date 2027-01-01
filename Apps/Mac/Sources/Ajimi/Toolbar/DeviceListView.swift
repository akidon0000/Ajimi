import AXSimCore
import SwiftUI

/// シミュレーターの一覧。端末ごとに、入っているアプリと名前を見て、選んで開ける。
struct DeviceListView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: SimulatorDevice?
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(groupedDevices, id: \.runtime) { group in
                    Section(group.runtime) {
                        ForEach(group.devices) { device in
                            row(for: device)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 520)
        .task { await model.loadDeviceApps() }
        .alert("Rename Simulator", isPresented: isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard let renaming else { return }
                Task { await model.renameDevice(udid: renaming.udid, to: newName) }
            }
        }
    }

    private func row(for device: SimulatorDevice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .fontWeight(.medium)
                    if device.udid == model.selectedDevice?.udid {
                        Text("Selected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(device.isBooted ? "Running" : "Not Running")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                appList(for: device)
            }
            Spacer(minLength: 8)
            Button {
                newName = device.name
                renaming = device
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help("Rename")
            Button("Select") {
                model.select(udid: device.udid)
                dismiss()
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func appList(for device: SimulatorDevice) -> some View {
        if let apps = model.deviceApps[device.udid] {
            if apps.isEmpty {
                Text("No apps installed by you")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Text(apps.map(\.displayName).joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(apps.map(\.bundleID).joined(separator: "\n"))
            }
        } else {
            Text("Loading apps…")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var isRenaming: Binding<Bool> {
        Binding(
            get: { renaming != nil },
            set: { isPresented in
                if !isPresented {
                    renaming = nil
                }
            }
        )
    }

    private var groupedDevices: [(runtime: String, devices: [SimulatorDevice])] {
        var groups = [(runtime: String, devices: [SimulatorDevice])]()
        for device in model.devices {
            if let index = groups.firstIndex(where: { $0.runtime == device.runtimeName }) {
                groups[index].devices.append(device)
            } else {
                groups.append((device.runtimeName, [device]))
            }
        }
        return groups
    }
}
