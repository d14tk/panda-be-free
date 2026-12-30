import PandaModels
import SwiftUI

/// All slots of an AMS unit. The nine slots of an AMS 3H are arranged like on the device:
/// even numbers in the back row, odd numbers in front.
public struct AMSSlotsView: View {
    private let amsId: Int
    private let trays: [AMSTray]
    private let activeTrayIndex: Int?
    private let isWidget: Bool
    private let onTap: ((AMSTray) -> Void)?

    public init(amsId: Int, trays: [AMSTray], activeTrayIndex: Int?, isWidget: Bool = false,
                onTap: ((AMSTray) -> Void)? = nil)
    {
        self.amsId = amsId
        self.trays = trays
        self.activeTrayIndex = activeTrayIndex
        self.isWidget = isWidget
        self.onTap = onTap
    }

    public var body: some View {
        if amsId == AMSType.rackUnitID {
            VStack(spacing: isWidget ? 6 : 10) {
                // Four slots in the back get the same width as five in front
                row(trays.filter { $0.id % 2 == 1 })
                    .padding(.horizontal, 30)
                row(trays.filter { $0.id % 2 == 0 })
            }
        } else {
            row(trays)
        }
    }

    private func row(_ trays: [AMSTray]) -> some View {
        HStack(spacing: isWidget && amsId == AMSType.rackUnitID ? 6 : 8) {
            ForEach(trays) { tray in
                AMSTrayView(
                    tray: tray,
                    slotLabel: tray.slotLabel(amsId: amsId),
                    isActive: tray.globalIndex(amsId: amsId) == activeTrayIndex,
                    isCompact: isWidget && amsId == AMSType.rackUnitID,
                    onTap: onTap.map { action in { action(tray) } }
                )
            }
        }
    }
}
