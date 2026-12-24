// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Observation
import SwiftUI

/// Window Layout module: what its page shows, kept while the module is on.
@Observable
final class WindowLayoutModule: NiftoModule {

    var descriptor: ModuleDescriptor { Self.descriptor }

    /// The tab shown. Kept here because the main window makes a new page each time the module is
    /// selected; not saved, so a new launch starts on the first tab.
    var selectedTab: WindowLayoutTab = .quick

    @ObservationIgnored private let context: ModuleContext
    @ObservationIgnored private let defaults: UserDefaults

    init(context: ModuleContext, defaults: UserDefaults = .standard) {
        self.context = context
        self.defaults = defaults
    }

    func start() {}

    func stop() {}

    func makeMainView() -> AnyView {
        AnyView(WindowLayoutPage(model: self))
    }

    func makeSettingsView() -> AnyView? { nil }
}
