// The phone as a remote for the lens (until the R1 ring arrives; the glasses' touchpad is hard to hit).
// It sends exactly the gestures the glasses send: swipe_down / swipe_up / single_tap / double_tap / long_press.
import SwiftUI
import UIKit

struct RemoteTab: View {
    @EnvironmentObject var glasses: Glasses
    @State private var last = ""

    private func send(_ gesture: String, _ label: String) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        last = label
        glasses.lastGesture = "remote: " + gesture
        glasses.lens.handle(gesture: gesture)
    }

    var body: some View {
        VStack(spacing: 14) {
            LensPreview(elements: glasses.lensPreview)   // what the glasses show right now
            Text(glasses.info.connected ? "Controls the lens" : "Glasses not connected")
                .font(.footnote).foregroundStyle(.secondary)

            // Touchpad: swipe up / down, tap, double tap, hold, like the glasses' arm.
            ZStack {
                RoundedRectangle(cornerRadius: 24).fill(Color.secondary.opacity(0.15))
                VStack(spacing: 6) {
                    Image(systemName: "hand.draw").font(.largeTitle)
                    Text("Swipe up / down · tap · double tap · hold").font(.footnote)
                    if !last.isEmpty { Text(last).font(.headline).padding(.top, 6) }
                }
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 30).onEnded { v in
                    if abs(v.translation.height) > abs(v.translation.width) {
                        if v.translation.height < 0 { send("swipe_up", "▲ up") } else { send("swipe_down", "▼ down") }
                    }
                }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { send("double_tap", "BACK") })
            .simultaneousGesture(TapGesture(count: 1).onEnded { send("single_tap", "OPEN") })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in send("long_press", "HOLD") })
            .frame(maxHeight: .infinity)

            // Big buttons for one hand.
            HStack(spacing: 12) {
                RemoteButton(title: "▲", sub: "up") { send("swipe_up", "▲ up") }
                RemoteButton(title: "▼", sub: "down") { send("swipe_down", "▼ down") }
            }
            HStack(spacing: 12) {
                RemoteButton(title: "BACK", sub: "double tap") { send("double_tap", "BACK") }
                RemoteButton(title: "OPEN", sub: "tap") { send("single_tap", "OPEN") }
                RemoteButton(title: "HOLD", sub: "menu") { send("long_press", "HOLD") }
            }
            Button(glasses.released ? "Take glasses back" : "Release glasses (for the Even app)") {
                if glasses.released { glasses.takeGlassesBack() } else { glasses.releaseGlasses() }
            }
            .font(.footnote)
            Button("Home (Welcome)") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                glasses.lens.goHome()
                last = "HOME"
            }
            .font(.footnote)
        }
        .padding()
    }
}

private struct RemoteButton: View {
    let title: String
    let sub: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.title2.bold())
                Text(sub).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 70)
        }
        .buttonStyle(.bordered)
    }
}
