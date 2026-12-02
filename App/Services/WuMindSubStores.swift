import Combine
import Foundation

/// Narrow Combine-projected billing & account observer over `WuMindStore`.
/// Views that only display balance/account/role can observe this slice instead of
/// `WuMindStore.shared` (53 `@Published` properties), eliminating full-subtree diff storms
/// during high-frequency chat streaming or background sync ticks.
@MainActor
final class WuMindBillingSliceObserver: ObservableObject {
    @Published private(set) var managedAccountID: String
    @Published private(set) var managedBalanceYuan: Double?
    @Published private(set) var registeredDisplayName: String
    @Published private(set) var registeredRole: String
    @Published private(set) var channel: WuMindChannel

    private var cancellables = Set<AnyCancellable>()

    init(store: WuMindStore = .shared) {
        self.managedAccountID = store.managedAccountID
        self.managedBalanceYuan = store.managedBalanceYuan
        self.registeredDisplayName = store.registeredDisplayName
        self.registeredRole = store.registeredRole
        self.channel = store.channel

        store.$managedAccountID
            .removeDuplicates()
            .sink { [weak self] in self?.managedAccountID = $0 }
            .store(in: &cancellables)
        store.$managedBalanceYuan
            .removeDuplicates()
            .sink { [weak self] in self?.managedBalanceYuan = $0 }
            .store(in: &cancellables)
        store.$registeredDisplayName
            .removeDuplicates()
            .sink { [weak self] in self?.registeredDisplayName = $0 }
            .store(in: &cancellables)
        store.$registeredRole
            .removeDuplicates()
            .sink { [weak self] in self?.registeredRole = $0 }
            .store(in: &cancellables)
        store.$channel
            .removeDuplicates()
            .sink { [weak self] in self?.channel = $0 }
            .store(in: &cancellables)
    }
}

/// Narrow Combine-projected active-model & routing observer over `WuMindStore`.
@MainActor
final class WuMindRoutingSliceObserver: ObservableObject {
    @Published private(set) var channel: WuMindChannel
    @Published private(set) var selectedProvider: WuMindProvider
    @Published private(set) var selectedModelID: String
    @Published private(set) var managedSelectedModelID: String
    @Published private(set) var gatewayBaseURL: String

    var hasGatewayURL: Bool {
        (try? WuMindGatewayConfiguration.address(gatewayBaseURL)) != nil
    }

    private var cancellables = Set<AnyCancellable>()

    init(store: WuMindStore = .shared) {
        self.channel = store.channel
        self.selectedProvider = store.selectedProvider
        self.selectedModelID = store.selectedModelID
        self.managedSelectedModelID = store.managedSelectedModelID
        self.gatewayBaseURL = store.gatewayBaseURL

        store.$channel
            .removeDuplicates()
            .sink { [weak self] in self?.channel = $0 }
            .store(in: &cancellables)
        store.$selectedProvider
            .removeDuplicates()
            .sink { [weak self] in self?.selectedProvider = $0 }
            .store(in: &cancellables)
        store.$selectedModelID
            .removeDuplicates()
            .sink { [weak self] in self?.selectedModelID = $0 }
            .store(in: &cancellables)
        store.$managedSelectedModelID
            .removeDuplicates()
            .sink { [weak self] in self?.managedSelectedModelID = $0 }
            .store(in: &cancellables)
        store.$gatewayBaseURL
            .removeDuplicates()
            .sink { [weak self] in self?.gatewayBaseURL = $0 }
            .store(in: &cancellables)
    }
}
