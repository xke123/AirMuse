import Foundation
import Domain
import Infrastructure

// MARK: - QQMusicProvider

/// Phase 1 QQ Music provider exposing authentication state backed by `SessionCoordinator`.
public actor QQMusicProvider: MusicAuthenticationProvider {
    public nonisolated let providerID: String = ProviderID.qqMusic.rawValue
    private let sessionCoordinator: SessionCoordinator

    public init(sessionCoordinator: SessionCoordinator) {
        self.sessionCoordinator = sessionCoordinator
    }

    public var isAuthenticated: Bool {
        get async {
            await sessionCoordinator.snapshot.sessionState == .authenticated
        }
    }

    public func authenticate() async throws {
        await sessionCoordinator.restoreFromStorage()
    }

    public func signOut() async throws {
        await sessionCoordinator.invalidate(reason: .userSignOut)
    }

    public func currentAccount() async -> MusicAccount? {
        await sessionCoordinator.snapshot.account
    }
}
