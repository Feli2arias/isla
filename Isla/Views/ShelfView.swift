import AppKit
import SwiftUI

struct ShelfView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let shelf = state.shelf
        Group { content(shelf) }
            .onAppear { shelf.pruneMissing() }
    }

    @ViewBuilder
    private func content(_ shelf: ShelfStore) -> some View {
        if shelf.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 26)).foregroundStyle(Palette.secondary)
                Text("Soltá archivos acá").font(.system(size: 13, weight: .semibold))
                Text("Quedan a mano hasta que los saques. Arrastralos a cualquier app o mandalos por AirDrop.")
                    .font(.system(size: 11)).foregroundStyle(Palette.tertiary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(state.notch.isDropTargeted ? Color.accentColor : Color.white.opacity(0.2))
            )
        } else {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items) { item in
                            ShelfTile(item: item) { shelf.remove(item) }
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
                VStack(spacing: 8) {
                    action("AirDrop", symbol: "airplayaudio") { shelf.airDrop() }
                    action("Vaciar", symbol: "trash") { shelf.clear() }
                }
                .frame(width: 92)
            }
        }
    }

    private func action(_ title: LocalizedStringKey, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ShelfTile: View {
    let item: ShelfItem
    let remove: () -> Void
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 5) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 52, height: 52)
            Text(item.name)
                .font(.system(size: 10))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 76)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(isHovering ? 0.08 : 0)))
        .overlay(alignment: .topTrailing) {
            if isHovering {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white, .gray)
                }
                .buttonStyle(.plain)
            }
        }
        .onHover { isHovering = $0 }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .onTapGesture { NSWorkspace.shared.open(item.url) }
        .help(item.url.path)
    }
}
