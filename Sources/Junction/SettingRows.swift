import JunctionCore
import SwiftUI

/// A small ⓘ beside a title or setting: its explanation opens in a popover (and shows as the tooltip), instead of a
/// caption under the controls.
struct InfoButton: View {
    let text: String
    /// What it explains, for VoiceOver ("About the sample rate").
    var label = "More information"
    @State private var shown = false

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            // Small and raised, like a superscript beside the title.
            Image(systemName: "info.circle")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 12, height: 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .offset(y: -4)
        .help(text)
        .accessibilityLabel(label)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 280, alignment: .leading)
                .padding(12)
        }
    }
}

/// A group box's title with an ⓘ beside it.
struct TitleWithInfo: View {
    let title: String
    let info: String

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
            InfoButton(text: info, label: "About \(title.lowercased())")
        }
    }
}

/// A setting as a line: its name (and ⓘ) on the left, its control on the right.
struct SettingRow<Content: View>: View {
    let title: String
    var info: String?
    @ViewBuilder let content: Content

    init(_ title: String, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.info = info
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 2) {
            Text(title).lineLimit(1)
            if let info { InfoButton(text: info, label: "About \(title.lowercased())") }
            Spacer(minLength: 8)
            content
        }
        .accessibilityElement(children: .contain)
    }
}

/// A choice shown as its current value with a chevron and no bezel (as in System Settings); its menu checks the
/// current one.
struct ValueMenu<Value: Hashable>: View {
    let title: String
    let selection: Binding<Value>
    let choices: [Value]
    let label: (Value) -> String
    /// What the closed menu shows, when not the current choice's label.
    var current: String?

    init(_ title: String, selection: Binding<Value>, choices: [Value], current: String? = nil,
         label: @escaping (Value) -> String) {
        self.title = title
        self.selection = selection
        self.choices = choices
        self.current = current
        self.label = label
    }

    var body: some View {
        Menu {
            Picker(title, selection: selection) {
                ForEach(choices, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(current ?? label(selection.wrappedValue))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(current ?? label(selection.wrappedValue))
    }
}

/// What apps see of a virtual device: one or both of its sides, or nothing (hidden from their lists).
enum AppsSee: Hashable {
    case sides(DeviceDirection)
    case hidden

    static let all: [AppsSee] = DeviceDirection.allCases.map(AppsSee.sides) + [.hidden]

    init(_ device: VirtualDevice) {
        self = device.isHidden ? .hidden : .sides(device.direction)
    }

    var title: String {
        switch self {
        case .sides(let direction): direction.title
        case .hidden: "Hidden"
        }
    }

    static let explanation = """
        Input and output: apps list it both as a microphone and as a speaker, and anything played into it comes back \
        out, so a streaming or call app can record it.
        Input only: a microphone, recording what this canvas sends into it.
        Output only: a speaker; what apps play into it comes out on the right of this canvas.
        Hidden: apps don't list it at all, but Junction still routes it.
        """
}

extension DeviceIcon {
    /// The symbol Junction shows for it (the driver's pictures are for other apps).
    var symbol: String {
        switch self {
        case .junction: "point.3.filled.connected.trianglepath.dotted"
        case .microphone: "mic.fill"
        case .speaker: "hifispeaker.fill"
        case .headphones: "headphones"
        case .stream: "dot.radiowaves.left.and.right"
        }
    }
}
