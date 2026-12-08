import SwiftUI
import AppKit
import OverlayCore

/// The settings window (menu bar › 設定…). Every change applies at once and is saved automatically.
struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var status: OverlayStatus
    var toggleVisible: () -> Void

    private var s: Binding<OverlaySettings> { $store.settings }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(status.summary).font(.callout).foregroundStyle(status.isError ? .red : .secondary)
                    Spacer()
                    Button(store.settings.visible ? "隠す（カメラ停止）" : "表示（カメラ開始）", action: toggleVisible)
                        .keyboardShortcut(.defaultAction)
                }
            }
            Section("見た目") {
                Picker("形", selection: s.shape) {
                    ForEach(OverlayShape.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("大きさ")
                    Slider(value: s.width, in: OverlaySettings.minWidth...OverlaySettings.maxWidth, step: 10)
                    Text("\(Int(store.settings.width)) pt").monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                Toggle("左右反転（鏡のように表示）", isOn: s.mirror)
                HStack {
                    Text("不透明度")
                    Slider(value: s.opacity, in: 0.2...1)
                    Text("\(Int(store.settings.opacity * 100))%").monospacedDigit().frame(width: 60, alignment: .trailing)
                }
            }
            Section("背景除去") {
                Toggle("背景を消す（人物のみのときは常にオン）", isOn: s.removeBackground)
                    .disabled(store.settings.shape == .person)
                Toggle("円・四角・角丸の中を背景色で塗る（部屋は映しません）", isOn: s.backdrop)
                    .disabled(store.settings.shape == .person)
                Picker("処理", selection: s.quality) {
                    ForEach(SegmentationQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                HStack {
                    Text("輪郭のぼかし")
                    Slider(value: s.edgeSoftness, in: 0...1)
                }
            }
            Section("位置と操作") {
                HStack {
                    Text("四隅へ移動")
                    Spacer()
                    ForEach(Corner.allCases, id: \.self) { corner in
                        Button(corner.label) { store.settings.placement = .corner(corner) }
                    }
                }
                Toggle("クリックを下のホワイトボードに通す（クリック透過）", isOn: s.clickThrough)
                Text("クリック透過をオフにすると、映像をドラッグして好きな位置へ動かし、右下の丸をドラッグして大きさを変えられます。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("映像はこのMacの中だけで処理します。録画・保存・送信はしません。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("メニューバーにアイコンが見えないとき（アイコンが多い・ノッチに隠れるなど）は、Finder でアプリをもう一度開くとこの画面が出ます。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("JLP Teacher Overlay を終了") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 760)
    }
}

/// What the menu and the settings window show about the camera.
final class OverlayStatus: ObservableObject {
    @Published var summary = "停止中"
    @Published var isError = false
}
