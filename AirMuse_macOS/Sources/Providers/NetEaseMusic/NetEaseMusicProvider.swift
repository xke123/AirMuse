import Foundation
import Domain
import Infrastructure

// MARK: - NetEaseMusicProvider

/// Phase 1 NetEase Cloud Music provider exposing authentication state backed by `SessionCoordinator`.
public actor NetEaseMusicProvider: MusicAuthenticationProvider {
    public nonisolated let providerID: String = ProviderID.neteaseMusic.rawValue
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
