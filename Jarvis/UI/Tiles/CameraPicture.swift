import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

/// A still picture from a camera, refreshed every so often through the hub.
struct CameraPicture: View {
    @Environment(HubStore.self) private var hub
    let entity: HubEntity
    var refreshSeconds: Double = 10
    /// Fill all the space given (on a board tile) instead of keeping a 16:9 box.
    var fill = false
    /// Ask for a still picture even from a camera that can go live. Nest
    /// cameras have none to give; a garage camera may.
    var tryStill = false

    @State private var image: PlatformImage?
    @State private var fetchedAt: Date?

    var body: some View {
        // Every camera box is the same 16:9 shape, whatever its picture is.
        Rectangle().fill(Theme.raised)
            // 16:9 normally; on a board tile, all the space the tile gives.
            .modifier(CameraBoxShape(fill: fill))
            .overlay {
            if let image {
                picture(image)
                    .resizable()
                    .scaledToFill()
            } else if hub.liveOnlyCameras.contains(entity.entityId), let saved = CameraSnapshots.shared.pictures[entity.entityId],
                      let savedImage = PlatformImage(data: saved) {
                picture(savedImage)
                    .resizable()
                    .scaledToFill()
                    .overlay(alignment: .topTrailing) {
                        if let when = CameraSnapshots.shared.takenAt[entity.entityId] {
                            Text(when.relativeText)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.55), in: Capsule())
                                .foregroundStyle(.white)
                                .padding(8)
                        }
                    }
            } else if hub.liveOnlyCameras.contains(entity.entityId) && !entity.isOffline {
                VStack(spacing: 6) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 34))
                    Text("Live view")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: entity.isOffline ? "video.slash" : "video")
                    .font(.title)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            }
            .overlay(alignment: .bottomLeading) {
            HStack(spacing: 6) {
                Text(entity.name)
                if entity.isOffline { Text("· offline") }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
            .padding(8)
            }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: entity.entityId) {
            while !Task.isCancelled {
                if !entity.isOffline, tryStill || !hub.liveOnlyCameras.contains(entity.entityId), let data = await hub.cameraPicture(entity.entityId) {
                    image = PlatformImage(data: data)
                    fetchedAt = Date()
                }
                try? await Task.sleep(nanoseconds: UInt64(refreshSeconds * 1_000_000_000))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(entity.name) camera\(entity.isOffline ? ", offline" : "")")
    }

    private func picture(_ image: PlatformImage) -> Image {
        #if os(macOS)
        return Image(nsImage: image)
        #else
        return Image(uiImage: image)
        #endif
    }
}

/// The camera box: 16:9, or every bit of the space given when `fill` is on.
private struct CameraBoxShape: ViewModifier {
    let fill: Bool
    func body(content: Content) -> some View {
        if fill {
            content.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        } else {
            content.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
        }
    }
}
