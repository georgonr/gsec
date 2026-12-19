//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct LegalInformationScreen: View {
    let context: LegalInformationScreenViewModel.Context
    @Environment(\.openURL) private var openURL
    
    // GSEC (D87)
    private static let gsecTerms: URL = "https://geopot.eu/terms"
    private static let gsecPrivacy: URL = "https://geopot.eu/privacy"
    private static let gsecDeleteAccount: URL = "https://geopot.eu/delete-account"
    private static let gsecContact: URL = "mailto:info@geopot.eu"
    
    var body: some View {
        Form {
            Section {
                // GSEC (D87): the legal pages live on geopot.eu (AppSettings keeps app.geopot.eu/*.html for the OAuth client
                // metadata, MAS wants them on the client_uri host; those addresses redirect here).
                // GSEC (D99): gsec's own copyright line
                ListRow(label: .plain(title: L10n.commonCopyright, description: "© 2026 GEOPOT"),
                        kind: .button { openURL(Self.gsecTerms) })
                ListRow(label: .plain(title: L10n.commonAcceptableUsePolicy),
                        kind: .button { openURL(Self.gsecTerms) })
                ListRow(label: .plain(title: L10n.commonPrivacyPolicy),
                        kind: .button { openURL(Self.gsecPrivacy) })
            }
            
            // GSEC (D87): App Store / Google Play — how to delete the account, and the operator's contact.
            Section {
                ListRow(label: .plain(title: "Delete account",
                                      description: "geopot.eu/delete-account"),
                        kind: .button { openURL(Self.gsecDeleteAccount) })
                ListRow(label: .plain(title: "Contact",
                                      description: "info@geopot.eu"),
                        kind: .button { openURL(Self.gsecContact) })
            }
            
            // GSEC: AGPL-3.0 §13 - offer the corresponding source of this modified build.
            Section {
                ListRow(label: .plain(title: "Source code (AGPL-3.0)",
                                      description: "github.com/georgonr/gsec-ios"),
                        kind: .button { openURL(context.viewState.sourceCodeURL) })
            } footer: {
                Text("gSec is a modified build of Element X iOS by Element Creations Ltd / New Vector Ltd, licensed under AGPL-3.0.")
                    .compoundListSectionFooter()
            }
        }
        .compoundList()
        .navigationTitle(L10n.commonAbout)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Previews

struct LegalInformationScreen_Previews: PreviewProvider, TestablePreview {
    static let viewModel = LegalInformationScreenViewModel(userSettings: .mock())
    static var previews: some View {
        LegalInformationScreen(context: viewModel.context)
    }
}
