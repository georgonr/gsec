// GSEC (L2c): voice message trim editor (sheet from the voice message preview in the composer).
import AVFoundation
import SwiftUI

@MainActor
public final class GsecVoiceTrimModel: ObservableObject {
    @Published public var range: GsecTrimRange
    @Published public private(set) var samples: [Float]
    @Published public private(set) var isPlaying = false
    @Published public private(set) var playhead: TimeInterval?

    let url: URL?
    private var player: AVAudioPlayer?
    private var timer: Timer?

    /// Loads waveform + duration from the recording.
    public init(url: URL) {
        self.url = url
        let duration = GsecAudioTrimmer.duration(of: url) ?? 0
        range = GsecTrimRange(duration: duration)
        samples = (try? GsecWaveform.samples(url: url, count: 120)) ?? []
    }

    /// Mock data (gallery, tests).
    public init(samples: [Float], duration: TimeInterval, start: TimeInterval = 0, end: TimeInterval? = nil) {
        url = nil
        self.samples = samples
        range = GsecTrimRange(duration: duration, start: start, end: end)
    }

    public func togglePlayback() {
        if isPlaying { stopPlayback(); return }
        guard let url, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        self.player = player
        player.currentTime = range.start
        player.play()
        isPlaying = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return }
                self.playhead = player.currentTime
                if !player.isPlaying || player.currentTime >= self.range.end { self.stopPlayback() }
            }
        }
    }

    public func stopPlayback() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        isPlaying = false
        playhead = nil
    }
}

public struct GsecVoiceTrimEditor: View {
    @ObservedObject var model: GsecVoiceTrimModel
    let onCancel: () -> Void
    let onTrim: (GsecTrimRange) -> Void

    public init(model: GsecVoiceTrimModel, onCancel: @escaping () -> Void, onTrim: @escaping (GsecTrimRange) -> Void) {
        self.model = model
        self.onCancel = onCancel
        self.onTrim = onTrim
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(gsecContentTr("gsec_voice_trim_hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                GsecTrimWaveform(samples: model.samples, range: $model.range, playhead: model.playhead)
                    .frame(height: 72)

                HStack {
                    Text(GsecContentFormat.preciseDuration(model.range.start))
                    Spacer()
                    Text(gsecContentTr("gsec_voice_trim_length", GsecContentFormat.preciseDuration(model.range.length)))
                        .fontWeight(.semibold)
                    Spacer()
                    Text(GsecContentFormat.preciseDuration(model.range.end))
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)

                Button {
                    model.togglePlayback()
                } label: {
                    Label(model.isPlaying ? gsecContentTr("gsec_voice_trim_stop") : gsecContentTr("gsec_voice_trim_play"),
                          systemImage: model.isPlaying ? "stop.fill" : "play.fill")
                }
                .buttonStyle(.bordered)
                .disabled(model.url == nil)

                Spacer()
            }
            .padding()
            .navigationTitle(gsecContentTr("gsec_voice_trim_title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(gsecContentTr("gsec_common_cancel")) {
                        model.stopPlayback()
                        onCancel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(gsecContentTr("gsec_voice_trim_apply")) {
                        model.stopPlayback()
                        onTrim(model.range)
                    }
                    .disabled(model.range.isFullRange)
                }
            }
            .onDisappear { model.stopPlayback() }
        }
    }
}

/// Waveform with two draggable handles; outside the selection is dimmed.
struct GsecTrimWaveform: View {
    let samples: [Float]
    @Binding var range: GsecTrimRange
    let playhead: TimeInterval?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            ZStack(alignment: .leading) {
                bars(width: width, height: height)
                // dim outside
                Rectangle().fill(Color.black.opacity(0.35))
                    .frame(width: max(0, width * range.startFraction))
                Rectangle().fill(Color.black.opacity(0.35))
                    .frame(width: max(0, width * (1 - range.endFraction)))
                    .offset(x: width * range.endFraction)
                // selection frame
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .frame(width: max(0, width * (range.endFraction - range.startFraction)))
                    .offset(x: width * range.startFraction)
                if let playhead, range.duration > 0 {
                    Rectangle().fill(Color.primary)
                        .frame(width: 2)
                        .offset(x: width * playhead / range.duration)
                }
                handle(height: height)
                    .offset(x: width * range.startFraction - 11)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim")).onChanged { value in
                        range.setStart(fraction: Double(value.location.x / max(width, 1)))
                    })
                    .accessibilityLabel(gsecContentTr("gsec_voice_trim_start_a11y"))
                    .accessibilityValue(GsecContentFormat.preciseDuration(range.start))
                    .accessibilityAdjustableAction { direction in
                        range.setStart(range.start + (direction == .increment ? 0.5 : -0.5))
                    }
                handle(height: height)
                    .offset(x: width * range.endFraction - 11)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim")).onChanged { value in
                        range.setEnd(fraction: Double(value.location.x / max(width, 1)))
                    })
                    .accessibilityLabel(gsecContentTr("gsec_voice_trim_end_a11y"))
                    .accessibilityValue(GsecContentFormat.preciseDuration(range.end))
                    .accessibilityAdjustableAction { direction in
                        range.setEnd(range.end + (direction == .increment ? 0.5 : -0.5))
                    }
            }
            .coordinateSpace(name: "trim")
        }
    }

    private func bars(width: CGFloat, height: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 1) {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                Capsule()
                    .fill(Color.primary.opacity(0.7))
                    .frame(height: max(3, CGFloat(sample) * height))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: width, height: height)
    }

    private func handle(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.accentColor)
            .frame(width: 22, height: height + 12)
            .overlay { Capsule().fill(Color.white).frame(width: 3, height: 18) }
            .contentShape(Rectangle().inset(by: -10))
    }
}

/// Scissors button for the voice message preview in the composer; presents the trim editor for `url`.
public struct GsecVoiceTrimButton: View {
    let url: URL
    let onTrim: (GsecTrimRange) -> Void
    @State private var model: GsecVoiceTrimModel?

    public init(url: URL, onTrim: @escaping (GsecTrimRange) -> Void) {
        self.url = url
        self.onTrim = onTrim
    }

    public var body: some View {
        Button {
            model = GsecVoiceTrimModel(url: url)
        } label: {
            Image(systemName: "scissors")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(gsecContentTr("gsec_voice_trim_title"))
        .sheet(item: Binding(get: { model.map(Identified.init) }, set: { model = $0?.model })) { identified in
            GsecVoiceTrimEditor(model: identified.model) {
                model = nil
            } onTrim: { range in
                model = nil
                onTrim(range)
            }
            .presentationDetents([.medium])
        }
    }

    private struct Identified: Identifiable {
        let model: GsecVoiceTrimModel
        var id: ObjectIdentifier { ObjectIdentifier(model) }
    }
}
