import SwiftUI

/// The app's cat. Drawn on a 100×90 canvas and scaled to fit.
struct CatFace: View {
    enum Mood { case awake, curious, asleep }
    var mood = Mood.awake

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 90)

            var head = Path()
            head.move(to: CGPoint(x: 14, y: 6))
            head.addLine(to: CGPoint(x: 38, y: 22))
            head.addQuadCurve(to: CGPoint(x: 62, y: 22), control: CGPoint(x: 50, y: 18))
            head.addLine(to: CGPoint(x: 86, y: 6))
            head.addQuadCurve(to: CGPoint(x: 94, y: 52), control: CGPoint(x: 94, y: 28))
            head.addCurve(to: CGPoint(x: 6, y: 52), control1: CGPoint(x: 94, y: 98), control2: CGPoint(x: 6, y: 98))
            head.addQuadCurve(to: CGPoint(x: 14, y: 6), control: CGPoint(x: 6, y: 28))
            context.fill(head, with: .color(Theme.fur))
            context.stroke(head, with: .color(Theme.fur), style: StrokeStyle(lineWidth: 4, lineJoin: .round))

            for x in [30.0, 70.0] {
                if mood == .asleep {
                    var lid = Path()
                    lid.move(to: CGPoint(x: x - 9, y: 48))
                    lid.addQuadCurve(to: CGPoint(x: x + 9, y: 48), control: CGPoint(x: x, y: 57))
                    context.stroke(lid, with: .color(Theme.eyes), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                } else {
                    context.fill(Path(ellipseIn: CGRect(x: x - 10, y: 38, width: 20, height: 20)), with: .color(Theme.eyes))
                    let pupil = mood == .curious ? 12.0 : 5.0
                    context.fill(Path(ellipseIn: CGRect(x: x - pupil / 2, y: 40, width: pupil, height: 16)), with: .color(.black))
                    context.fill(Path(ellipseIn: CGRect(x: x + 1, y: 42, width: 4, height: 4)), with: .color(.white))
                }
            }

            var nose = Path()
            nose.move(to: CGPoint(x: 46, y: 62))
            nose.addLine(to: CGPoint(x: 54, y: 62))
            nose.addLine(to: CGPoint(x: 50, y: 66))
            nose.closeSubpath()
            context.fill(nose, with: .color(Theme.nose))
            context.stroke(nose, with: .color(Theme.nose), style: StrokeStyle(lineWidth: 2, lineJoin: .round))

            var mouth = Path()
            mouth.move(to: CGPoint(x: 42, y: 70))
            mouth.addQuadCurve(to: CGPoint(x: 50, y: 69), control: CGPoint(x: 47, y: 75))
            mouth.addQuadCurve(to: CGPoint(x: 58, y: 70), control: CGPoint(x: 53, y: 75))
            context.stroke(mouth, with: .color(Theme.nose), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
        .aspectRatio(100 / 90, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

#Preview {
    VStack {
        CatFace()
        CatFace(mood: .curious)
        CatFace(mood: .asleep)
    }
    .padding(60)
}
