//
// GSEC (D95, D97): gsec map URLs and disappearing message helpers.
//

@testable import ElementX
import Foundation
import Testing

@MainActor
struct GsecMapsAndRoomSettingsTests {
    private let gsecMaps = MapTilerConfiguration(baseURL: "https://app.geopot.eu/maps/styles",
                                                 apiKey: "",
                                                 lightStyleID: "liberty",
                                                 darkStyleID: "dark")
    
    @Test
    func gsecMapStyleURLs() {
        #expect(gsecMaps.isEnabled)
        #expect(gsecMaps.interactiveMapURL(for: .light) == URL(string: "https://app.geopot.eu/maps/styles/liberty"))
        #expect(gsecMaps.interactiveMapURL(for: .dark) == URL(string: "https://app.geopot.eu/maps/styles/dark"))
        #expect(gsecMaps.staticMapTileImageURL(for: .light,
                                               coordinates: .init(latitude: 48.1, longitude: 17.1),
                                               zoomLevel: 15,
                                               size: .init(width: 300, height: 200),
                                               attribution: .bottomLeft) == nil)
    }
    
    @Test
    func retentionOptions() {
        #expect(GsecRetentionOption(maxLifetime: 300_000) == .fiveMinutes)
        #expect(GsecRetentionOption(maxLifetime: 604_800_000) == .oneWeek)
        #expect(GsecRetentionOption(maxLifetime: nil) == .off)
        #expect(GsecRetentionOption(maxLifetime: 1234) == nil)
        #expect(GsecStateContent.maxLifetime(in: ["max_lifetime": 3_600_000]) == 3_600_000)
        #expect(GsecStateContent.maxLifetime(in: [:]) == nil)
        #expect(GsecStateContent.screenProtectionEnabled(in: ["enabled": true]))
        #expect(!GsecStateContent.screenProtectionEnabled(in: [:]))
    }
    
    @Test
    func gsecStateEventTypes() {
        // The Rust SDK reports m.room.retention under its unstable MSC1763 name in the timeline.
        #expect(GsecStateEventStrings.isGsecStateEvent("m.room.retention"))
        #expect(GsecStateEventStrings.isGsecStateEvent("org.matrix.msc1763.retention"))
        #expect(GsecStateEventStrings.isGsecStateEvent("eu.geopot.gsec.screen_protection"))
        #expect(!GsecStateEventStrings.isGsecStateEvent("com.example.other"))
        let json = #"{"type":"org.matrix.msc1763.retention","content":{"max_lifetime":300000},"origin_server_ts":1}"#
        #expect(GsecStateEventStrings.text(eventType: "org.matrix.msc1763.retention", eventJSON: json, senderDisplayName: "Jana") != nil)
    }
}
