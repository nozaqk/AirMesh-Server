// AirMesh desktop design tokens.
//
// Single source of truth for colour and metrics so every screen stays consistent.
// This file is loaded as a QQmlComponent, so it must evaluate to a single expression.
({
    // Surfaces, darkest to lightest.
    bg: "#0B0F14",
    surface: "#111823",
    surfaceRaised: "#161F2B",
    surfaceHover: "#1C2735",
    sidebar: "#0E141D",
    border: "#233041",
    borderStrong: "#2E3F53",

    // Text.
    textPrimary: "#E6EDF3",
    textSecondary: "#9BAAB9",
    textMuted: "#6B7C8F",

    // Brand. Sampled from packaging/icons/app-icon.png so the UI matches the app mark:
    // the hexagon/circuit ring is a mint-to-emerald gradient (#22FFB5 -> #1E9D73).
    brand: "#22DDA0",
    brandBright: "#22FFB5",
    brandDeep: "#1E9D73",
    brandSoft: "#0C2A22",
    brandBorder: "#1B5C46",

    // Accents.
    accent: "#3B9EFF",
    accentDeep: "#1F6FD0",
    accentSoft: "#12293F",
    success: "#2EA043",
    successSoft: "#0F2A1B",
    warning: "#D29922",
    warningSoft: "#2E2409",
    danger: "#F85149",
    dangerSoft: "#331314",
    purple: "#A371F7",

    // Radii.
    radiusSm: 6,
    radiusMd: 10,
    radiusLg: 14,

    // Metrics.
    topBarHeight: 58,
    sidebarWidth: 248,
    gutter: 24
})
