import CoreGraphics

enum AccessoryWindowPresentation {
    static func repairedFrame(
        windowFrame: CGRect,
        visibleFrames: [CGRect],
        preferredVisibleFrame: CGRect?,
        isFirstPresentation: Bool
    ) -> CGRect? {
        guard !visibleFrames.isEmpty else { return nil }
        let target = targetFrame(
            windowFrame: windowFrame,
            visibleFrames: visibleFrames,
            preferredVisibleFrame: preferredVisibleFrame,
            preferExplicit: isFirstPresentation
        )

        let size = CGSize(
            width: min(windowFrame.width, target.width),
            height: min(windowFrame.height, target.height)
        )
        if isFirstPresentation {
            return centeredFrame(size: size, in: target)
        }

        guard !target.contains(windowFrame) else { return nil }
        return WindowFit.fitted(windowFrame, into: target)
    }

    private static func targetFrame(
        windowFrame: CGRect,
        visibleFrames: [CGRect],
        preferredVisibleFrame: CGRect?,
        preferExplicit: Bool
    ) -> CGRect {
        if preferExplicit, let preferredVisibleFrame,
           visibleFrames.contains(preferredVisibleFrame) {
            return preferredVisibleFrame
        }
        let best = visibleFrames.max {
            intersectionArea(windowFrame, $0) < intersectionArea(windowFrame, $1)
        }
        if let best, intersectionArea(windowFrame, best) > 0 { return best }
        if let preferredVisibleFrame, visibleFrames.contains(preferredVisibleFrame) {
            return preferredVisibleFrame
        }
        return visibleFrames[0]
    }

    private static func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull else { return 0 }
        return intersection.width * intersection.height
    }

    private static func centeredFrame(size: CGSize, in bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

}
