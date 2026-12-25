import SwiftUI

/// The conversion as a thick band with round ends, in the colors of the app icon: cyan going in, violet coming out.
/// The color under the band's head belongs to its position, so the band changes color as the work goes on.
struct ProgressRing: View {
    /// 0...1, or nil while the length of the work is not known yet.
    var fraction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    var body: some View {
        ZStack {
            Circle().inset(by: Band.width / 2)
                .stroke(Color.primary.opacity(0.08), lineWidth: Band.width)
            if let fraction {
                band(fraction)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: fraction)
                    .transition(.opacity)
            } else if !reduceMotion {
                band(0.22)
                    .rotationEffect(.degrees(isSpinning ? 360 : 0))
                    .animation(.linear(duration: 1.4).repeatForever(autoreverses: false), value: isSpinning)
                    .onAppear { isSpinning = true }
                    .onDisappear { isSpinning = false }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: fraction == nil)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// The band, and a blurred copy of it behind that makes it glow.
    private func band(_ fraction: Double) -> some View {
        Band(fraction: fraction)
            .background { Band(fraction: fraction).blur(radius: 10).opacity(0.45) }
    }
}

/// `Animatable`, so that the head, its color and the length of the band move together.
private struct Band: View, Animatable {
    static let width = 22.0
    static let colors: [Color] = [
        Color(red: 0.10, green: 0.93, blue: 1.00), Color(red: 0.05, green: 0.55, blue: 1.00),
        Color(red: 0.42, green: 0.33, blue: 1.00), Color(red: 0.80, green: 0.38, blue: 1.00),
    ]
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        ZStack {
            Circle().inset(by: Self.width / 2)
                .trim(from: 0, to: fraction)
                .stroke(AngularGradient(colors: Self.colors, center: .center, startAngle: .zero, endAngle: .degrees(360)),
                        lineWidth: Self.width)
                .rotationEffect(.degrees(-90))
            end(Self.colors[0], at: 0)
            // The head casts a shadow on the band, which shows where it is when it comes round to the start.
            end(Self.color(at: fraction), at: fraction, shadow: 0.35)
        }
        .overlay {                                                   // light from above, as on the icon
            Circle().inset(by: 1)
                .trim(from: 0, to: fraction)
                .rotation(.degrees(-90))                             // turns the shape only: the light stays above
                .stroke(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0)], startPoint: .top, endPoint: .center),
                        lineWidth: 1.5)
        }
        .mask { Circle().inset(by: Self.width / 2).stroke(lineWidth: Self.width) }
    }

    private func end(_ color: Color, at fraction: Double, shadow: Double = 0) -> some View {
        VStack {
            Circle().fill(color).frame(width: Self.width, height: Self.width)
                .shadow(color: .black.opacity(shadow), radius: 4)
            Spacer(minLength: 0)
        }
        .rotationEffect(.degrees(360 * fraction))
    }

    static func color(at fraction: Double) -> Color {
        let position = min(max(fraction, 0), 1) * Double(colors.count - 1)
        let index = min(Int(position), colors.count - 2)
        return colors[index].mix(with: colors[index + 1], by: position - Double(index), in: .device)
    }
}
