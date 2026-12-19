// GSEC (L2c): simulator gallery — every new screen with mock data, no network, no camera.
import SwiftUI

public enum GsecContentGallery {
    @MainActor
    public static var screens: [(id: String, title: String, view: AnyView)] {
        [
            ("l2c-round-video-recorder", gsecContentTr("gsec_round_video_new"),
             AnyView(GsecRoundVideoRecorderScreen(model: GsecRoundVideoRecorderModel(camera: nil), onCancel: { }, onSend: { _ in }))),
            ("l2c-round-video-bubble", gsecContentTr("gsec_round_video"),
             AnyView(GalleryRoundVideoBubbles())),
            ("l2c-voice-trim", gsecContentTr("gsec_voice_trim_title"),
             AnyView(GsecVoiceTrimEditor(model: GsecVoiceTrimModel(samples: Mock.waveform, duration: 14.6, start: 1.8, end: 11.2),
                                         onCancel: { }, onTrim: { _ in }))),
            ("l2c-checklist-bubble", gsecContentTr("gsec_checklist"),
             AnyView(GalleryChecklistBubble())),
            ("l2c-checklist-composer", gsecContentTr("gsec_checklist_new"),
             AnyView(GsecChecklistComposerScreen(model: GsecChecklistComposerModel(title: Mock.checklistTitle,
                                                                                   items: Mock.composerItems,
                                                                                   allowOthersToAdd: true),
                                                 onCancel: { }, onCreate: { _ in })))
        ]
    }

    enum Mock {
        static let waveform: [Float] = (0..<120).map { i in
            let x = Double(i)
            return Float(0.15 + 0.75 * abs(sin(x / 5.0) * cos(x / 13.0)))
        }

        // Gallery content is user data (what people would type), shown in the language of the strings.
        static var checklistTitle: String { gsecContentTr("gsec_gallery_checklist_title") }
        static var composerItems: [String] {
            [gsecContentTr("gsec_gallery_item_1"), gsecContentTr("gsec_gallery_item_2"), ""]
        }

        static var checklistState: GsecChecklistState {
            let items = ["gsec_gallery_item_1", "gsec_gallery_item_2", "gsec_gallery_item_3"].enumerated().map {
                GsecChecklist.Item(id: "i\($0.offset)", text: gsecContentTr($0.element))
            }
            let checklist = GsecChecklist(id: "gallery", title: checklistTitle, items: items, allowOthersToAdd: true)
            let now = Date(timeIntervalSince1970: 1_764_331_200) // fixed for stable screenshots
            let reactions = [
                GsecReaction(key: GsecChecklist.tickKey(items[0].text),
                             senders: [.init(userID: "@jana:geopot.eu", date: now.addingTimeInterval(-3600))]),
                GsecReaction(key: GsecChecklist.tickKey(items[2].text),
                             senders: [.init(userID: "@me:geopot.eu", date: now.addingTimeInterval(-600)),
                                       .init(userID: "@jana:geopot.eu", date: now.addingTimeInterval(-300))]),
                GsecReaction(key: GsecChecklist.addKey(gsecContentTr("gsec_gallery_item_4")),
                             senders: [.init(userID: "@peter:geopot.eu", date: now.addingTimeInterval(-120))])
            ]
            return GsecChecklistAggregator.aggregate(checklist: checklist, authorID: "@me:geopot.eu", reactions: reactions)
        }

        static func name(_ userID: String) -> String {
            String(userID.dropFirst().prefix { $0 != ":" }).capitalized
        }
    }
}

private struct GalleryChecklistBubble: View {
    @State private var state = GsecContentGallery.Mock.checklistState

    var body: some View {
        ScrollView {
            GsecChecklistBubble(state: state, ownUserID: "@me:geopot.eu", displayName: GsecContentGallery.Mock.name) { _ in }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.gray.opacity(0.15)))
                .padding()
        }
    }
}

private struct GalleryRoundVideoBubbles: View {
    var body: some View {
        VStack(spacing: 24) {
            HStack {
                GsecRoundVideoBubble(duration: 23, loadVideo: { nil }) { GsecRoundVideoPlaceholder() }
                Spacer()
            }
            HStack {
                Spacer()
                GsecRoundVideoBubble(duration: 59, diameter: 180, loadVideo: { nil }) { GsecRoundVideoPlaceholder() }
            }
        }
        .padding()
    }
}
