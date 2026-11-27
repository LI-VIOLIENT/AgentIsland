import AppKit
import Foundation

public let agentIslandSoundIds: Set<String> = [
    "startup-chime",
    "ring-chime",
    "item-found",
    "gem-collect",
    "item-fanfare",
    "victory-fanfare",
    "error-buzz",
    "secret-chime",
]

public let agentIslandSoundChoices: [(id: String, label: String)] = [
    ("none", "静音"),
    ("gem-collect", "Gem Collect (清脆完成音)"),
    ("victory-fanfare", "Victory Fanfare (胜利号角)"),
    ("item-fanfare", "Item Fanfare (成就提示)"),
    ("item-found", "Item Found (发现提示)"),
    ("ring-chime", "Ring Chime (风铃)"),
    ("secret-chime", "Secret Chime (轻提示)"),
    ("startup-chime", "Startup Chime (启动音)"),
    ("error-buzz", "Error Buzz (错误提示)"),
]

public enum AgentIslandResourceLocator {
    public static func baseDirectories() -> [URL] {
        var urls: [URL] = []
        let env = ProcessInfo.processInfo.environment
        if let dir = env["AGENT_ISLAND_ASSET_DIR"] ?? env["XDT_AGENT_ISLAND_ASSET_DIR"], !dir.isEmpty {
            urls.append(URL(fileURLWithPath: dir, isDirectory: true))
        }
        if let mainRes = Bundle.main.resourceURL {
            urls.append(mainRes)
            urls.append(mainRes.appendingPathComponent("Resources", isDirectory: true))
        }
        #if SWIFT_PACKAGE
        if let modRes = Bundle.module.resourceURL {
            urls.append(modRes)
            urls.append(modRes.appendingPathComponent("Resources", isDirectory: true))
        }
        #endif
        if let exe = CommandLine.arguments.first, !exe.isEmpty {
            let exeDir = URL(fileURLWithPath: exe).deletingLastPathComponent()
            urls.append(exeDir)
            urls.append(exeDir.appendingPathComponent("Resources", isDirectory: true))
        }
        urls.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Sources/AgentIsland/Resources", isDirectory: true)
        )
        return urls
    }

    public static func fileURL(subpath: String, fileName: String) -> URL? {
        for base in baseDirectories() {
            let candidate = subpath.isEmpty
                ? base.appendingPathComponent(fileName)
                : base.appendingPathComponent(subpath, isDirectory: true).appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}

public final class AgentIslandSoundPlayer: NSObject, NSSoundDelegate {
    public static let shared = AgentIslandSoundPlayer()

    private var activeSounds: [NSSound] = []

    public func play(soundId: String) {
        guard soundId != "none",
              agentIslandSoundIds.contains(soundId),
              let url = AgentIslandResourceLocator.fileURL(subpath: "sounds", fileName: "\(soundId).mp3") else {
            return
        }
        play(url: url)
    }

    private func play(url: URL) {
        guard let sound = NSSound(contentsOf: url, byReference: false) else {
            return
        }
        sound.volume = 0.58
        sound.delegate = self
        activeSounds.append(sound)
        sound.play()
    }

    public func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        activeSounds.removeAll { $0 === sound }
    }
}

enum AgentIslandAssets {
    static let runningAgentGifImage: NSImage? = {
        guard let url = AgentIslandResourceLocator.fileURL(subpath: "", fileName: "running-agent.gif"),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.size = NSSize(width: 128, height: 128)
        return image
    }()

    static let tararaMascotImage = mascotImage(fileName: "tarara.png", size: NSSize(width: 128, height: 128))
    static let boliMascotImage = mascotImage(fileName: "boli.png", size: NSSize(width: 128, height: 128))
    static let whitesnowMascotImage = mascotImage(fileName: "whitesnow.png", size: NSSize(width: 134, height: 134))
    static let annieMascotImage = mascotImage(fileName: "annie.png", size: NSSize(width: 128, height: 128))
    static let chakuMascotImage = mascotImage(fileName: "chaku.png", size: NSSize(width: 128, height: 128))
    static let muffinMascotImage = mascotImage(fileName: "muffin.png", size: NSSize(width: 128, height: 128))
    static let cindyMascotImage = mascotImage(fileName: "cindy.png", size: NSSize(width: 128, height: 128))
    static let blackcatMascotImage = mascotImage(fileName: "blackcat.png", size: NSSize(width: 128, height: 128))
    static let erikaMascotImage = mascotImage(fileName: "erika.png", size: NSSize(width: 128, height: 128))

    private static func mascotImage(fileName: String, size: NSSize) -> NSImage? {
        guard let url = AgentIslandResourceLocator.fileURL(subpath: "mascots", fileName: fileName),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.size = size
        return image
    }
}
