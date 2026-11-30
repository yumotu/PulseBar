#include "layout.h"

#include <algorithm>

namespace pulsebar {
namespace {

constexpr int kPadding = 16;
constexpr int kGap = 10;
constexpr int kHeaderHeight = 52;
constexpr int kFooterHeight = 26;
constexpr int kMachineHeight = 30;
constexpr int kWindowRailWidth = 320;
constexpr int kMinCardHeight = 104;
constexpr int kMaxCardHeight = 176;

int S(int value, double scale) { return static_cast<int>(static_cast<double>(value) * scale + 0.5); }

}  // namespace

DashboardLayout ComputePanelLayout(int width, int height, double scale) {
    DashboardLayout layout;
    const int padding = S(kPadding, scale);
    const int gap = S(kGap, scale);
    const int content = std::max(0, width - padding * 2);
    const int left = padding;

    layout.header = LayoutRect{left, S(8, scale), content, S(kHeaderHeight, scale)};
    layout.footer =
        LayoutRect{left, height - S(kFooterHeight, scale) - S(6, scale), content, S(kFooterHeight, scale)};

    int cursor = layout.header.bottom() + gap;
    const int cardWidth = (content - gap) / 2;

    const int reservedForRanking = S(150, scale);
    const int reservedForNetwork = S(96, scale);
    const int availableForCards =
        std::max(0, layout.footer.y - gap - cursor - reservedForNetwork - gap -
                        reservedForRanking - gap - S(kMachineHeight, scale) - gap);
    const int cardHeight =
        std::clamp(availableForCards / 2, S(kMinCardHeight, scale), S(kMaxCardHeight, scale));

    for (int row = 0; row < 2; ++row) {
        const int y = cursor + row * (cardHeight + gap);
        layout.cards[row * 2 + 0] = LayoutRect{left, y, cardWidth, cardHeight};
        layout.cards[row * 2 + 1] = LayoutRect{left + cardWidth + gap, y, cardWidth, cardHeight};
    }

    cursor += cardHeight * 2 + gap * 2;
    layout.network = LayoutRect{left, cursor, content, reservedForNetwork};
    cursor = layout.network.bottom() + gap;

    layout.machine = LayoutRect{left, layout.footer.y - gap - S(kMachineHeight, scale), content,
                                S(kMachineHeight, scale)};
    layout.ranking = LayoutRect{left, cursor, content, std::max(0, layout.machine.y - gap - cursor)};
    return layout;
}

DashboardLayout ComputeWindowLayout(int width, int height, double scale) {
    DashboardLayout layout;
    const int padding = S(kPadding, scale);
    const int gap = S(kGap, scale);
    const int railWidth = std::min(S(kWindowRailWidth, scale), std::max(0, width - S(520, scale)));
    const int leftWidth = std::max(0, width - padding * 2 - gap - railWidth);
    const int left = padding;
    const int railLeft = left + leftWidth + gap;

    layout.header = LayoutRect{left, S(10, scale), leftWidth, S(kHeaderHeight, scale)};
    layout.footer =
        LayoutRect{left, height - S(kFooterHeight, scale) - S(6, scale), width - padding * 2,
                   S(kFooterHeight, scale)};

    const int railTop = layout.header.bottom() + gap;
    layout.ranking =
        LayoutRect{railLeft, railTop, railWidth, std::max(0, layout.footer.y - gap - railTop)};

    int cursor = layout.header.bottom() + gap;
    const int cardWidth = (leftWidth - gap) / 2;
    const int bodyBottom = layout.footer.y - gap;
    const int reservedForNetwork = S(104, scale);
    const int reservedForMachine = S(kMachineHeight, scale) + gap;
    const int availableForCards =
        std::max(0, bodyBottom - cursor - reservedForNetwork - gap - reservedForMachine);
    const int cardHeight =
        std::clamp(availableForCards / 2, S(kMinCardHeight, scale), S(kMaxCardHeight, scale));

    for (int row = 0; row < 2; ++row) {
        const int y = cursor + row * (cardHeight + gap);
        layout.cards[row * 2 + 0] = LayoutRect{left, y, cardWidth, cardHeight};
        layout.cards[row * 2 + 1] = LayoutRect{left + cardWidth + gap, y, cardWidth, cardHeight};
    }

    cursor += cardHeight * 2 + gap * 2;
    layout.machine =
        LayoutRect{left, bodyBottom - S(kMachineHeight, scale), leftWidth, S(kMachineHeight, scale)};
    layout.network = LayoutRect{left, cursor, leftWidth, std::max(0, layout.machine.y - gap - cursor)};
    return layout;
}

}  // namespace pulsebar
