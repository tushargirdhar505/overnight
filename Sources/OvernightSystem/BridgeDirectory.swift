import Foundation
import OvernightCore

/// The folder holding the bridge socket: ~/Library/Application Support/Overnight, mode 0700.
/// Only you can enter it, so no other user can reach the socket, not even in the moment
/// between creating the socket and locking down its own permissions.
public enum BridgeDirectory {
    public enum Error: Swift.Error, Equatable {
        case notAPrivateDirectory
    }

    public static func directory(homeDirectory: String) -> String {
        (socketPath(homeDirectory: homeDirectory) as NSString).deletingLastPathComponent
    }

    public static func socketPath(homeDirectory: String) -> String {
        BridgeConfig.defaultSocketPath(homeDirectory: homeDirectory)
    }

    /// Creates the folder (0700) or tightens an existing one. Refuses symlinks, files,
    /// and folders owned by someone else.
    public static func prepare(_ path: String) throws {
        var info = stat()
        if lstat(path, &info) != 0 {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            guard lstat(path, &info) == 0 else { throw Error.notAPrivateDirectory }
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == getuid() else { throw Error.notAPrivateDirectory }
        guard chmod(path, 0o700) == 0 else { throw Error.notAPrivateDirectory }
    }
}
