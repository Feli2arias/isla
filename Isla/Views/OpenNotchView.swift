import IslaCore
import SwiftUI

struct OpenNotchView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 8) {
            HeaderBar()
                .frame(height: state.notch.notchSize.height)
            Group {
                if let approval = state.hooks.approvals.first {
                    ApprovalCard(approval: approval, position: 1, total: state.hooks.approvals.count)
                        .id(approval.id)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                } else {
                    switch state.notch.tab {
                    case .home: HomeView()
                    case .shelf: ShelfView()
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }
}

struct HeaderBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                tab(.home, symbol: "house.fill", help: String(localized: "Inicio"))
                tab(.shelf, symbol: "tray.full.fill", help: String(localized: "Estante"), badge: state.shelf.items.count)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: state.notch.notchSize.width + 8)

            HStack(spacing: 2) {
                ForEach(state.battery.accessories.prefix(1)) { accessory in
                    HStack(spacing: 3) {
                        Image(systemName: Headphones.symbol(for: accessory.name)).font(.system(size: 11))
                        Text("\(accessory.percent)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                    }
                    .foregroundStyle(Palette.secondary)
                    .help(Headphones.shortName(accessory.name))
                    .padding(.trailing, 6)
                }
                if state.battery.hasBattery { battery }
                IconButton(symbol: "cup.and.saucer.fill", isOn: state.keepAwake.isOn, help: state.keepAwake.isOn ? String(localized: "La Mac no se va a dormir") : String(localized: "Mantener la Mac despierta")) {
                    state.keepAwake.isOn.toggle()
                }
                IconButton(
                    symbol: "laptopcomputer",
                    isOn: state.lidMode.isOn,
                    help: state.lidMode.isOn ? String(localized: "Podés cerrar la tapa: la Mac sigue trabajando") : String(localized: "Seguir trabajando con la tapa cerrada")
                ) {
                    let turningOn = !state.lidMode.isOn
                    state.lidMode.toggle()
                    if turningOn, state.lidMode.isOn {
                        state.notch.show(Toast(symbol: "laptopcomputer", tint: .yellow, title: String(localized: "Tapa cerrada"), detail: String(localized: "Podés cerrarla: sigo trabajando"), trailing: nil))
                    }
                }
                .opacity(state.lidMode.isBusy ? 0.5 : 1)
                IconButton(symbol: "gearshape.fill", help: String(localized: "Ajustes")) { state.showSettings() }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var battery: some View {
        let level = state.battery.percent
        let symbol = state.battery.isCharging ? "battery.100percent.bolt" : level > 75 ? "battery.100percent" : level > 50 ? "battery.75percent" : level > 25 ? "battery.50percent" : "battery.25percent"
        return HStack(spacing: 3) {
            Text("\(level)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
            Image(systemName: symbol).font(.system(size: 13))
                .foregroundStyle(level <= 20 && !state.battery.isPluggedIn ? Color.red : (state.battery.isPluggedIn ? Color.green : Palette.secondary))
        }
        .foregroundStyle(Palette.secondary)
        .padding(.trailing, 6)
    }

    private func tab(_ tab: NotchTab, symbol: String, help: String, badge: Int = 0) -> some View {
        let selected = state.notch.tab == tab
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { state.notch.tab = tab }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                if badge > 0 { Text("\(badge)").font(.system(size: 10, weight: .bold)).monospacedDigit() }
            }
            .foregroundStyle(selected ? Color.black : Palette.secondary)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(selected ? Color.white : Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct HomeView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if state.notch.musicFocus, state.media.track != nil {
            MusicFocusView(onArtworkTap: { state.setMusicFocus(false) })
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(alignment: .leading) {
                    // The cover's colors bleed softly into the glass.
                    Circle()
                        .fill(state.media.accent.opacity(0.35))
                        .frame(width: 320, height: 320)
                        .blur(radius: 80)
                        .offset(x: -60)
                        .allowsHitTesting(false)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else {
            HStack(spacing: 10) {
                MusicCard().frame(width: 290)
                AgentsCard().frame(maxWidth: .infinity)
                UsageCard().frame(width: 184)
            }
            .transition(.opacity)
        }
    }
}
