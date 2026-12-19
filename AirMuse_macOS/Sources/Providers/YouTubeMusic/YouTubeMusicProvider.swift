import Foundation
import Domain
import Infrastructure

// MARK: - YouTubeMusicProvider

/// Phase 1 YouTube Music provider exposing authentication state backed by `SessionCoordinator`.
public actor YouTubeMusicProvider: MusicAuthenticationProvider {
    public nonisolated let providerID: String = ProviderID.youtubeMusic.rawValue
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
