import Foundation
import Testing
@testable import RemapperCore

// Checks the Material 3 scheme generator against Google's reference implementation, against the published baseline,
// and against the contrast the scheme rules promise.
//
// Two official sources, read 2026-11-18:
//   - Reference implementation: the npm package @material/material-color-utilities 0.4.0 (Google), run with the
//     CorePalette.of palettes and the default 2021 spec. Its output for every tested seed, mode and contrast level is
//     the referenceSchemes table below.
//   - Tone-based variant: the same package's SchemeTonalSpot (default 2021 spec), for the .tonalSpot variant (see
//     tonalSpotReferenceSchemes). Both tables came from one throwaway script outside the repo, bundled with esbuild.
//   - Published baseline (seed #6750A4): Material Web's token set, tokens/versions/v0_192/_md-ref-palette.scss and
//     _md-sys-color.scss (github.com/material-components/material-web, last changed 2025-10-07). Those palette values
//     were produced by an earlier generator and differ from the reference implementation by one or two steps in a
//     channel; see baselineSchemeMatchesPublishedValues.

private func hex(_ c: DesignColour) -> UInt32 {
    func byte(_ v: Double) -> UInt32 { UInt32((v * 255).rounded()) }
    return byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
}

/// True when every channel of two `0xRRGGBB` colours is within `steps` of the other.
private func close(_ a: UInt32, _ b: UInt32, within steps: Int = 2) -> Bool {
    [UInt32(16), 8, 0].allSatisfy { shift in abs(Int((a >> shift) & 0xFF) - Int((b >> shift) & 0xFF)) <= steps }
}

/// HCT chroma of a colour, to compare how colourful two accents are.
private func chroma(_ c: DesignColour) -> Double { MaterialHct(argb: c.argb).chroma }

private let baselineSeed = DesignColour(hex: 0x6750A4)

/// Every fixed seed the Appearance setting offers (ColourSeed.presetSeedHexes: Perch green, violet, ocean, amber and
/// rose), so this list can never drift from the setting. The reference tables below were generated for the same five.
private let testedSeeds: [UInt32] = ColourSeed.presetSeedHexes

private let contrastLevels: [MaterialContrast] = [.standard, .medium, .high]

/// Each on-colour and the role it is drawn on.
private let onColourPairs: [(MaterialRole, MaterialRole)] = [
    (.onPrimary, .primary), (.onPrimaryContainer, .primaryContainer),
    (.onSecondary, .secondary), (.onSecondaryContainer, .secondaryContainer),
    (.onTertiary, .tertiary), (.onTertiaryContainer, .tertiaryContainer),
    (.onError, .error), (.onErrorContainer, .errorContainer),
    (.onSurface, .surface), (.onSurfaceVariant, .surfaceVariant), (.inverseOnSurface, .inverseSurface),
]

/// Text on every surface tier, which the scheme rules guard through the highest surface (surface dim or bright).
private let surfaceTextPairs: [(MaterialRole, MaterialRole)] = [MaterialRole.surface, .surfaceDim, .surfaceBright,
    .surfaceContainerLowest, .surfaceContainerLow, .surfaceContainer, .surfaceContainerHigh, .surfaceContainerHighest]
    .flatMap { [(MaterialRole.onSurface, $0), (MaterialRole.onSurfaceVariant, $0)] }

/// Output of @material/material-color-utilities 0.4.0: seed, dark, contrast, then every role in MaterialRole.allCases
/// order as RRGGBB.
private let referenceSchemes: [(UInt32, Bool, MaterialContrast, String)] = [
    (0x4BB04A, false, .standard, "006e16 ffffff 92fa89 00530e 53634e ffffff d6e8ce 3c4b38 38656a ffffff bcebf0 1e4d52 ba1a1a ffffff ffdad6 93000a f9faf3 1a1c19 dee5d8 42493f dadad4 f9faf3 ffffff f3f4ee eeeee8 e8e9e2 e2e3dd 73796f c2c8bd 2f312d f1f1eb 77dd70 000000 000000"),
    (0x4BB04A, false, .medium, "004009 ffffff 0d7f1e ffffff 2b3a28 ffffff 61725c ffffff 073c41 ffffff 477479 ffffff 740006 ffffff cf2c27 ffffff f9faf3 0f120e dee5d8 32382f c6c7c1 f9faf3 ffffff f3f4ee e8e9e2 dcddd7 d1d2cc 4e544b 696f65 2f312d f1f1eb 77dd70 000000 000000"),
    (0x4BB04A, false, .high, "003506 ffffff 00560f ffffff 21301f ffffff 3e4d3a ffffff 003236 ffffff 215054 ffffff 600004 ffffff 98000a ffffff f9faf3 000000 dee5d8 000000 b8b9b3 f9faf3 ffffff f1f1eb e2e3dd d4d5cf c6c7c1 282e26 454b42 2f312d ffffff 77dd70 000000 000000"),
    (0x4BB04A, true, .standard, "77dd70 003907 00530e 92fa89 baccb3 263423 3c4b38 d6e8ce a0cfd3 00363b 1e4d52 bcebf0 ffb4ab 690005 93000a ffdad6 121411 e2e3dd 42493f c2c8bd 121411 383a36 0c0f0c 1a1c19 1e201d 282b27 333531 8c9388 42493f e2e3dd 2f312d 006e16 000000 000000"),
    (0x4BB04A, true, .medium, "8cf484 002d04 3fa440 000000 d0e2c8 1b2919 85957f 000000 b6e5ea 002b2e 6b989d 000000 ffd2cc 540003 ff5449 000000 121411 ffffff 42493f d8ded2 121411 434541 060805 1c1e1b 262925 31332f 3c3e3a aeb4a8 8c9287 e2e3dd 282b27 00540e 000000 000000"),
    (0x4BB04A, true, .high, "c5ffba 000000 73d96d 000f01 e3f5db 000000 b6c8af 030e03 c9f8fd 000000 9ccbcf 000e0f ffece9 000000 ffaea4 220001 121411 ffffff 42493f ffffff 121411 4f514c 000000 1e201d 2f312d 3a3c38 454743 ecf2e5 bec5b9 e2e3dd 000000 00540e 000000 000000"),
    (0x006494, false, .standard, "006494 ffffff cbe6ff 004b71 50606f ffffff d3e4f6 394956 65587b ffffff ebdcff 4d4162 ba1a1a ffffff ffdad6 93000a f9f9fc 1a1c1e dde3ea 41474d d9dadd f9f9fc ffffff f3f3f6 edeef1 e8e8eb e2e2e5 72787e c1c7ce 2e3133 f0f0f3 8ecdff 000000 000000"),
    (0x006494, false, .medium, "003a58 ffffff 0073aa ffffff 283845 ffffff 5f6f7e ffffff 3c3050 ffffff 74678a ffffff 740006 ffffff cf2c27 ffffff f9f9fc 0f1114 dde3ea 31373d c6c6c9 f9f9fc ffffff f3f3f6 e8e8eb dcdde0 d1d1d4 4d5359 686e74 2e3133 f0f0f3 8ecdff 000000 000000"),
    (0x006494, false, .high, "002f49 ffffff 004e74 ffffff 1e2e3b ffffff 3b4b59 ffffff 322646 ffffff 504365 ffffff 600004 ffffff 98000a ffffff f9f9fc 000000 dde3ea 000000 b8b9bc f9f9fc ffffff f0f0f3 e2e2e5 d4d4d7 c6c6c9 272d32 444a50 2e3133 ffffff 8ecdff 000000 000000"),
    (0x006494, true, .standard, "8ecdff 00344f 004b71 cbe6ff b8c8d9 22323f 394956 d3e4f6 d0c0e8 362b4a 4d4162 ebdcff ffb4ab 690005 93000a ffdad6 111416 e2e2e5 41474d c1c7ce 111416 37393c 0c0e11 1a1c1e 1e2022 282a2d 333537 8b9198 41474d e2e2e5 2e3133 006494 000000 000000"),
    (0x006494, true, .medium, "bee0ff 00283f 3b98d4 000000 cddeef 172734 8293a2 000000 e6d5fe 2b203f 998ab0 000000 ffd2cc 540003 ff5449 000000 111416 ffffff 41474d d7dde4 111416 434547 060809 1c1e20 26282a 313335 3c3e40 adb2b9 8b9198 e2e2e5 282a2d 004c72 000000 000000"),
    (0x006494, true, .high, "e5f1ff 000000 85caff 000c18 e5f1ff 000000 b4c5d5 000c18 f6ecff 000000 ccbce4 100523 ffece9 000000 ffaea4 220001 111416 ffffff 41474d ffffff 111416 4e5053 000000 1e2022 2e3133 3a3c3e 454749 ebf0f8 bdc3ca e2e2e5 000000 004c72 000000 000000"),
    (0xFFC107, false, .standard, "785900 ffffff ffdf9e 5b4300 6b5d3f ffffff f5e0bb 52452a 4a6547 ffffff ccebc4 334d31 ba1a1a ffffff ffdad6 93000a fff8f2 1e1b16 ede1cf 4d4639 e0d9d0 fff8f2 ffffff faf2e9 f5ede4 efe7de e9e1d8 7f7667 d0c5b4 33302a f7efe7 fabd00 000000 000000"),
    (0xFFC107, false, .medium, "473300 ffffff 8b6700 ffffff 41351b ffffff 7b6b4d ffffff 223c21 ffffff 587455 ffffff 740006 ffffff cf2c27 ffffff fff8f2 13110c ede1cf 3c3529 ccc5bd fff8f2 ffffff faf2e9 efe7de e3dcd3 d8d0c8 595244 746c5d 33302a f7efe7 fabd00 000000 000000"),
    (0xFFC107, false, .high, "3a2900 ffffff 5e4500 ffffff 362b11 ffffff 55472c ffffff 183218 ffffff 355033 ffffff 600004 ffffff 98000a ffffff fff8f2 000000 ede1cf 000000 beb8af fff8f2 ffffff f7efe7 e9e1d8 dbd3cb ccc5bd 322b1f 50483b 33302a ffffff fabd00 000000 000000"),
    (0xFFC107, true, .standard, "fabd00 3f2e00 5b4300 ffdf9e d8c4a0 3a2f15 52452a f5e0bb b0cfaa 1d361c 334d31 ccebc4 ffb4ab 690005 93000a ffdad6 16130e e9e1d8 4d4639 d0c5b4 16130e 3c3933 100e09 1e1b16 221f1a 2d2924 38342e 998f80 4d4639 e9e1d8 33302a 785900 000000 000000"),
    (0xFFC107, true, .medium, "ffd783 322300 b78a00 000000 eedab5 2f240c a08f6e 000000 c6e5be 122b12 7b9876 000000 ffd2cc 540003 ff5449 000000 16130e ffffff 4d4639 e7dbc9 16130e 48443e 090704 201d18 2b2722 36322c 413d37 bbb1a0 998f7f e9e1d8 2d2a24 5d4400 000000 000000"),
    (0xFFC107, true, .high, "ffeed1 000000 f5b900 110a00 ffeed1 000000 d4c09d 110a00 d9f9d1 000000 accba6 000f01 ffece9 000000 ffaea4 220001 16130e ffffff 4d4639 ffffff 16130e 544f49 000000 221f1a 33302a 3f3b35 4a4640 fbeedc ccc1b0 e9e1d8 000000 5d4400 000000 000000"),
    (0x984061, false, .standard, "984061 ffffff ffd9e2 7b2949 74565f ffffff ffd9e2 5a3f47 7c5635 ffffff ffdcc2 623f20 ba1a1a ffffff ffdad6 93000a fff8f8 201a1b f2dde2 514347 e3d7d9 fff8f8 ffffff fdf1f2 f7ebec f1e5e7 ebe0e1 837377 d5c2c6 352f30 faeeef ffb0c8 000000 000000"),
    (0x984061, false, .medium, "651739 ffffff aa4f70 ffffff 482f37 ffffff 84656d ffffff 4e2f11 ffffff 8d6542 ffffff 740006 ffffff cf2c27 ffffff fff8f8 151011 f2dde2 403336 cfc4c5 fff8f8 ffffff fdf1f2 f1e5e7 e6dadc dacfd0 5d4f52 79696d 352f30 faeeef ffb0c8 000000 000000"),
    (0x984061, false, .high, "580b2f ffffff 7e2b4c ffffff 3d252d ffffff 5d424a ffffff 432508 ffffff 644122 ffffff 600004 ffffff 98000a ffffff fff8f8 000000 f2dde2 000000 c1b6b8 fff8f8 ffffff faeeef ebe0e1 ddd2d3 cfc4c5 35292c 544649 352f30 ffffff ffb0c8 000000 000000"),
    (0x984061, true, .standard, "ffb0c8 5e1133 7b2949 ffd9e2 e2bdc6 422931 5a3f47 ffd9e2 efbd94 48290c 623f20 ffdcc2 ffb4ab 690005 93000a ffdad6 171213 ebe0e1 514347 d5c2c6 171213 3e3739 120d0e 201a1b 241e1f 2f282a 3a3334 9e8c90 514347 ebe0e1 352f30 984061 000000 000000"),
    (0x984061, true, .medium, "ffd0dd 4f0328 d57194 000000 f9d2dc 361f26 aa8891 000000 ffd4b3 3b1f03 b48862 000000 ffd2cc 540003 ff5449 000000 171213 ffffff 514347 ecd7db 171213 4a4344 0a0607 221c1d 2c2628 373132 433c3d c0adb1 9d8c90 ebe0e1 2f282a 7c2a4b 000000 000000"),
    (0x984061, true, .high, "ffebef 000000 ffabc5 20000c ffebef 000000 deb9c3 18060c ffede0 000000 ebb990 160800 ffece9 000000 ffaea4 220001 171213 ffffff 514347 ffffff 171213 564e50 000000 241e1f 352f30 413a3b 4c4546 ffebef d1bec2 ebe0e1 000000 7c2a4b 000000 000000"),
    (0x6750A4, false, .standard, "6750a4 ffffff e9ddff 4f378a 625b71 ffffff e8def8 4a4458 7e5260 ffffff ffd9e3 633b48 ba1a1a ffffff ffdad6 93000a fdf8fd 1c1b1e e7e0eb 49454e ddd8dd fdf8fd ffffff f7f2f7 f2ecf1 ece7eb e6e1e6 7a757f cac4cf 313033 f4eff4 cfbcff 000000 000000"),
    (0x6750A4, false, .medium, "3e2578 ffffff 765fb4 ffffff 393347 ffffff 716a80 ffffff 502b38 ffffff 8e606f ffffff 740006 ffffff cf2c27 ffffff fdf8fd 121114 e7e0eb 38353d cac5ca fdf8fd ffffff f7f2f7 ece7eb e0dbe0 d5d0d5 54515a 6f6b75 313033 f4eff4 cfbcff 000000 000000"),
    (0x6750A4, false, .high, "33196e ffffff 513a8d ffffff 2f293c ffffff 4c465b ffffff 45212e ffffff 663d4b ffffff 600004 ffffff 98000a ffffff fdf8fd 000000 e7e0eb 000000 bcb7bc fdf8fd ffffff f4eff4 e6e1e6 d8d3d8 cac5ca 2e2b33 4b4851 313033 ffffff cfbcff 000000 000000"),
    (0x6750A4, true, .standard, "cfbcff 381e72 4f378a e9ddff cbc2db 332d41 4a4458 e8def8 efb8c8 4a2532 633b48 ffd9e3 ffb4ab 690005 93000a ffdad6 141316 e6e1e6 49454e cac4cf 141316 3a383c 0f0e11 1c1b1e 201f22 2b292d 363438 948f99 49454e e6e1e6 313033 6750a4 000000 000000"),
    (0x6750A4, true, .medium, "e3d6ff 2d1067 9a83db 000000 e2d8f2 282336 958da4 000000 ffd0dd 3d1a27 b58392 000000 ffd2cc 540003 ff5449 000000 141316 ffffff 49454e e0dae5 141316 464448 08070a 1e1d20 29272b 343236 3f3d41 b5b0bb 938e99 e6e1e6 2b292d 50388c 000000 000000"),
    (0x6750A4, true, .high, "f5edff 000000 ccb8ff 0f0033 f5edff 000000 c8bfd8 0d081a ffebef 000000 ebb4c4 1d020d ffece9 000000 ffaea4 220001 141316 ffffff 49454e ffffff 141316 524f53 000000 201f22 313033 3d3b3e 48464a f4eef9 c6c0cb e6e1e6 000000 50388c 000000 000000"),
]

/// Output of @material/material-color-utilities 0.4.0's SchemeTonalSpot (Hct.fromInt(seed), default 2021 spec and phone
/// platform: primary chroma 36, secondary 16, tertiary hue + 60 at chroma 24, neutral 6, neutral variant 8, error hue 25
/// chroma 84), same seeds, modes, contrast levels and role order as referenceSchemes above.
private let tonalSpotReferenceSchemes: [(UInt32, Bool, MaterialContrast, String)] = [
    (0x4BB04A, false, .standard, "3d6838 ffffff bdf0b3 255023 53634e ffffff d6e8ce 3c4b38 38656a ffffff bcebf0 1e4d52 ba1a1a ffffff ffdad6 93000a f7fbf1 191d17 dee5d8 42493f d8dbd2 f7fbf1 ffffff f2f5eb ecefe6 e6e9e0 e0e4da 73796f c2c8bd 2d322b eff2e8 a2d399 000000 000000"),
    (0x4BB04A, false, .medium, "133f13 ffffff 4b7846 ffffff 2b3a28 ffffff 61725c ffffff 073c41 ffffff 477479 ffffff 740006 ffffff cf2c27 ffffff f7fbf1 0e120d dee5d8 32382f c4c8bf f7fbf1 ffffff f2f5eb e6e9e0 dbded5 cfd3ca 4e544b 696f65 2d322b eff2e8 a2d399 000000 000000"),
    (0x4BB04A, false, .high, "07340a ffffff 275225 ffffff 21301f ffffff 3e4d3a ffffff 003236 ffffff 215054 ffffff 600004 ffffff 98000a ffffff f7fbf1 000000 dee5d8 000000 b6bab1 f7fbf1 ffffff eff2e8 e0e4da d2d6cd c4c8bf 282e26 454b42 2d322b ffffff a2d399 000000 000000"),
    (0x4BB04A, true, .standard, "a2d399 0c390e 255023 bdf0b3 baccb3 263423 3c4b38 d6e8ce a0cfd3 00363b 1e4d52 bcebf0 ffb4ab 690005 93000a ffdad6 10140f e0e4da 42493f c2c8bd 10140f 363a34 0b0f0a 191d17 1d211b 272b25 323630 8c9388 42493f e0e4da 2d322b 3d6838 000000 000000"),
    (0x4BB04A, true, .medium, "b7eaad 002d05 6e9c67 000000 d0e2c8 1b2919 85957f 000000 b6e5ea 002b2e 6b989d 000000 ffd2cc 540003 ff5449 000000 10140f ffffff 42493f d8ded2 10140f 41463f 050805 1b1f19 252923 30342e 3b3f38 aeb4a8 8c9287 e0e4da 272b25 265124 000000 000000"),
    (0x4BB04A, true, .high, "cbfebf 000000 9ecf95 000f01 e3f5db 000000 b6c8af 030e03 c9f8fd 000000 9ccbcf 000e0f ffece9 000000 ffaea4 220001 10140f ffffff 42493f ffffff 10140f 4d514a 000000 1d211b 2d322b 383d36 444841 ecf2e5 bec5b9 e0e4da 000000 265124 000000 000000"),
    (0x006494, false, .standard, "29638a ffffff cbe6ff 004b71 50606f ffffff d3e4f6 394956 65587b ffffff ebdcff 4d4162 ba1a1a ffffff ffdad6 93000a f7f9ff 181c20 dde3ea 41474d d7dadf f7f9ff ffffff f1f4f9 ebeef3 e5e8ed e0e3e8 72787e c1c7ce 2d3135 eef1f6 97ccf8 000000 000000"),
    (0x006494, false, .medium, "003a58 ffffff 3a729a ffffff 283845 ffffff 5f6f7e ffffff 3c3050 ffffff 74678a ffffff 740006 ffffff cf2c27 ffffff f7f9ff 0e1215 dde3ea 31373d c4c7cc f7f9ff ffffff f1f4f9 e5e8ed dadde2 cfd2d7 4d5359 686e74 2d3135 eef1f6 97ccf8 000000 000000"),
    (0x006494, false, .high, "002f49 ffffff 054e73 ffffff 1e2e3b ffffff 3b4b59 ffffff 322646 ffffff 504365 ffffff 600004 ffffff 98000a ffffff f7f9ff 000000 dde3ea 000000 b6b9be f7f9ff ffffff eef1f6 e0e3e8 d2d4da c4c7cc 272d32 444a50 2d3135 ffffff 97ccf8 000000 000000"),
    (0x006494, true, .standard, "97ccf8 00344f 004b71 cbe6ff b8c8d9 22323f 394956 d3e4f6 d0c0e8 362b4a 4d4162 ebdcff ffb4ab 690005 93000a ffdad6 101417 e0e3e8 41474d c1c7ce 101417 363a3e 0b0f12 181c20 1c2024 262a2e 313539 8b9198 41474d e0e3e8 2d3135 29638a 000000 000000"),
    (0x006494, true, .medium, "bee0ff 00283f 6096bf 000000 cddeef 172734 8293a2 000000 e6d5fe 2b203f 998ab0 000000 ffd2cc 540003 ff5449 000000 101417 ffffff 41474d d7dde4 101417 414549 05080b 1a1e22 24282c 2f3337 3a3e42 adb2b9 8b9198 e0e3e8 262a2e 024c72 000000 000000"),
    (0x006494, true, .high, "e5f1ff 000000 93c8f4 000c18 e5f1ff 000000 b4c5d5 000c18 f6ecff 000000 ccbce4 100523 ffece9 000000 ffaea4 220001 101417 ffffff 41474d ffffff 101417 4d5055 000000 1c2024 2d3135 383c40 43474b ebf0f8 bdc3ca e0e3e8 000000 024c72 000000 000000"),
    (0xFFC107, false, .standard, "775a0b ffffff ffdf9e 5b4300 6b5d3f ffffff f5e0bb 52452a 4a6547 ffffff ccebc4 334d31 ba1a1a ffffff ffdad6 93000a fff8f2 1f1b13 ede1cf 4d4639 e2d9cc fff8f2 ffffff fcf2e5 f6ecdf f1e7d9 ebe1d4 7f7667 d0c5b4 353027 f9efe2 e9c16c 000000 000000"),
    (0xFFC107, false, .medium, "473300 ffffff 88681c ffffff 41351b ffffff 7b6b4d ffffff 223c21 ffffff 587455 ffffff 740006 ffffff cf2c27 ffffff fff8f2 141109 ede1cf 3c3529 cec5b8 fff8f2 ffffff fcf2e5 f1e7d9 e5dbce dad0c3 595244 746c5d 353027 f9efe2 e9c16c 000000 000000"),
    (0xFFC107, false, .high, "3a2900 ffffff 5e4500 ffffff 362b11 ffffff 55472c ffffff 183218 ffffff 355033 ffffff 600004 ffffff 98000a ffffff fff8f2 000000 ede1cf 000000 c0b8ab fff8f2 ffffff f9efe2 ebe1d4 ddd3c6 cec5b8 322b1f 50483b 353027 ffffff e9c16c 000000 000000"),
    (0xFFC107, true, .standard, "e9c16c 3f2e00 5b4300 ffdf9e d8c4a0 3a2f15 52452a f5e0bb b0cfaa 1d361c 334d31 ccebc4 ffb4ab 690005 93000a ffdad6 17130b ebe1d4 4d4639 d0c5b4 17130b 3e382f 110e07 1f1b13 231f17 2e2921 39342b 998f80 4d4639 ebe1d4 353027 775a0b 000000 000000"),
    (0xFFC107, true, .medium, "ffd783 322300 af8c3d 000000 eedab5 2f240c a08f6e 000000 c6e5be 122b12 7b9876 000000 ffd2cc 540003 ff5449 000000 17130b ffffff 4d4639 e7dbc9 17130b 49443a 0a0703 211d15 2c271f 373229 423d34 bbb1a0 998f7f ebe1d4 2e2921 5d4400 000000 000000"),
    (0xFFC107, true, .high, "ffeed1 000000 e5be69 110a00 ffeed1 000000 d4c09d 110a00 d9f9d1 000000 accba6 000f01 ffece9 000000 ffaea4 220001 17130b ffffff 4d4639 ffffff 17130b 554f45 000000 231f17 353027 403b31 4c463c fbeedc ccc1b0 ebe1d4 000000 5d4400 000000 000000"),
    (0x984061, false, .standard, "8c4a60 ffffff ffd9e2 703349 74565f ffffff ffd9e2 5a3f47 7c5635 ffffff ffdcc2 623f20 ba1a1a ffffff ffdad6 93000a fff8f8 22191c f2dde2 514347 e6d6d9 fff8f8 ffffff fff0f2 faeaed f5e4e7 efdfe1 837377 d5c2c6 372e30 fdedef ffb0c8 000000 000000"),
    (0x984061, false, .medium, "5b2238 ffffff 9d586f ffffff 482f37 ffffff 84656d ffffff 4e2f11 ffffff 8d6542 ffffff 740006 ffffff cf2c27 ffffff fff8f8 170f11 f2dde2 403336 d2c3c5 fff8f8 ffffff fff0f2 f5e4e7 e9d9dc ddced1 5d4f52 79696d 372e30 fdedef ffb0c8 000000 000000"),
    (0x984061, false, .high, "4f182e ffffff 72354b ffffff 3d252d ffffff 5d424a ffffff 432508 ffffff 644122 ffffff 600004 ffffff 98000a ffffff fff8f8 000000 f2dde2 000000 c4b5b8 fff8f8 ffffff fdedef efdfe1 e0d1d3 d2c3c5 35292c 544649 372e30 ffffff ffb0c8 000000 000000"),
    (0x984061, true, .standard, "ffb0c8 541d32 703349 ffd9e2 e2bdc6 422931 5a3f47 ffd9e2 efbd94 48290c 623f20 ffdcc2 ffb4ab 690005 93000a ffdad6 191113 efdfe1 514347 d5c2c6 191113 413739 140c0e 22191c 261d20 31282a 3c3235 9e8c90 514347 efdfe1 372e30 8c4a60 000000 000000"),
    (0x984061, true, .medium, "ffd0dd 471227 c67b93 000000 f9d2dc 361f26 aa8891 000000 ffd4b3 3b1f03 b48862 000000 ffd2cc 540003 ff5449 000000 191113 ffffff 514347 ecd7db 191113 4c4244 0c0607 241b1e 2f2628 3a3032 453b3d c0adb1 9d8c90 efdfe1 31282a 71344a 000000 000000"),
    (0x984061, true, .high, "ffebef 000000 feabc5 20000c ffebef 000000 deb9c3 18060c ffede0 000000 ebb990 160800 ffece9 000000 ffaea4 220001 191113 ffffff 514347 ffffff 191113 584d50 000000 261d20 372e30 43393b 4f4446 ffebef d1bec2 efdfe1 000000 71344a 000000 000000"),
    (0x6750A4, false, .standard, "65558f ffffff e9ddff 4d3d75 625b71 ffffff e8def8 4a4458 7e5260 ffffff ffd9e3 633b48 ba1a1a ffffff ffdad6 93000a fdf7ff 1d1b20 e7e0eb 49454e ded8e0 fdf7ff ffffff f8f2fa f2ecf4 ece6ee e6e0e9 7a757f cac4cf 322f35 f5eff7 cfbdfe 000000 000000"),
    (0x6750A4, false, .medium, "3c2d63 ffffff 74649f ffffff 393347 ffffff 716a80 ffffff 502b38 ffffff 8e606f ffffff 740006 ffffff cf2c27 ffffff fdf7ff 121016 e7e0eb 38353d cac5cc fdf7ff ffffff f8f2fa ece6ee e1dbe3 d5d0d8 54515a 6f6b75 322f35 f5eff7 cfbdfe 000000 000000"),
    (0x6750A4, false, .high, "312259 ffffff 4f4078 ffffff 2f293c ffffff 4c465b ffffff 45212e ffffff 663d4b ffffff 600004 ffffff 98000a ffffff fdf7ff 000000 e7e0eb 000000 bcb7bf fdf7ff ffffff f5eff7 e6e0e9 d8d2da cac5cc 2e2b33 4b4851 322f35 ffffff cfbdfe 000000 000000"),
    (0x6750A4, true, .standard, "cfbdfe 36275d 4d3d75 e9ddff cbc2db 332d41 4a4458 e8def8 efb8c8 4a2532 633b48 ffd9e3 ffb4ab 690005 93000a ffdad6 141218 e6e0e9 49454e cac4cf 141218 3b383e 0f0d13 1d1b20 211f24 2b292f 36343a 948f99 49454e e6e0e9 322f35 65558f 000000 000000"),
    (0x6750A4, true, .medium, "e3d6ff 2b1b52 9887c5 000000 e2d8f2 282336 958da4 000000 ffd0dd 3d1a27 b58392 000000 ffd2cc 540003 ff5449 000000 141218 ffffff 49454e e0dae5 141218 46434a 08070b 1f1d22 29272d 343138 3f3c43 b5b0bb 938e99 e6e0e9 2b292f 4e3f77 000000 000000"),
    (0x6750A4, true, .high, "f5edff 000000 cbb9fa 0f0033 f5edff 000000 c8bfd8 0d081a ffebef 000000 ebb4c4 1d020d ffece9 000000 ffaea4 220001 141218 ffffff 49454e ffffff 141218 524f55 000000 211f24 322f35 3d3a41 48464c f4eef9 c6c0cb e6e0e9 000000 4e3f77 000000 000000"),
]

struct MaterialColourTests {
    @Test func baselineSchemeMatchesPublishedValues() {
        let s = MaterialScheme.make(seed: baselineSeed, dark: false, contrast: .standard)
        // Exact values: the reference implementation. Second column: the published baseline token, which every role
        // here matches to within two steps per channel.
        let expected: [(MaterialRole, UInt32, UInt32)] = [
            (.primary, 0x6750A4, 0x6750A4),
            (.onPrimary, 0xFFFFFF, 0xFFFFFF),
            (.primaryContainer, 0xE9DDFF, 0xEADDFF),
            // Material Web's v0_192 sys-color tokens map on-primary-container to primary10 (#21005D); the reference
            // spec (color_spec_2021.ts) now uses tone 30 in light schemes, which is primary30 (#4F378B) in the
            // published palette. The generator follows the reference spec.
            (.onPrimaryContainer, 0x4F378A, 0x4F378B),
            (.secondary, 0x625B71, 0x625B71),
            (.tertiary, 0x7E5260, 0x7D5260),
            (.surface, 0xFDF8FD, 0xFEF7FF),
            (.onSurface, 0x1C1B1E, 0x1D1B20),
            (.outline, 0x7A757F, 0x79747E),
        ]
        for (role, reference, published) in expected {
            #expect(hex(s[role]) == reference, "\(role)")
            #expect(close(hex(s[role]), published), "\(role) is far from the published \(String(published, radix: 16))")
        }
        // Error is the one role the published baseline sets by hand (#B3261E); the reference rule (hue 25, chroma 84)
        // gives #BA1A1A.
        #expect(hex(s[.error]) == 0xBA1A1A)
    }

    @Test func darkSchemeDiffersAndKeepsPairs() {
        let light = MaterialScheme.make(seed: baselineSeed, dark: false, contrast: .standard)
        let dark = MaterialScheme.make(seed: baselineSeed, dark: true, contrast: .standard)
        #expect(light != dark)
        // Reference values, then the published dark baseline (primary80, primary20, primary30, primary90, neutral6,
        // neutral90).
        let expected: [(MaterialRole, UInt32, UInt32)] = [
            (.primary, 0xCFBCFF, 0xD0BCFF),
            (.onPrimary, 0x381E72, 0x381E72),
            (.primaryContainer, 0x4F378A, 0x4F378B),
            (.onPrimaryContainer, 0xE9DDFF, 0xEADDFF),
            (.surface, 0x141316, 0x141218),
            (.onSurface, 0xE6E1E6, 0xE6E0E9),
        ]
        for (role, reference, published) in expected {
            #expect(hex(dark[role]) == reference, "\(role)")
            #expect(close(hex(dark[role]), published, within: 3), "\(role)")
        }
        // The pairs flip: dark text on light accents, light text on dark containers and surfaces.
        #expect(Contrast.luminance(dark[.onPrimary]) < Contrast.luminance(dark[.primary]))
        #expect(Contrast.luminance(dark[.onPrimaryContainer]) > Contrast.luminance(dark[.primaryContainer]))
        #expect(Contrast.luminance(dark[.onSurface]) > Contrast.luminance(dark[.surface]))
        #expect(Contrast.luminance(light[.onSurface]) < Contrast.luminance(light[.surface]))
        for (on, under) in onColourPairs {
            #expect(Contrast.ratio(dark[on], on: dark[under]) >= Contrast.minimumText, "\(on) on \(under)")
        }
    }

    @Test func schemesMatchTheReferenceImplementation() {
        for (seed, dark, level, expected) in referenceSchemes {
            let s = MaterialScheme.make(seed: DesignColour(hex: seed), dark: dark, contrast: level)
            let actual = MaterialRole.allCases.map { String(format: "%06x", hex(s[$0])) }.joined(separator: " ")
            #expect(actual == expected, "seed \(String(seed, radix: 16)) dark \(dark) \(level)")
        }
    }

    @Test func tonalPaletteMatchesReferenceTestValues() {
        // material-color-utilities palettes/palettes_test.ts, CorePalette ofBlue: primary palette of #0000FF.
        let blue = MaterialHct(argb: 0xFF0000FF)
        let a1 = MaterialTonalPalette(hue: blue.hue, chroma: max(48, blue.chroma))
        let expected: [(Double, UInt32)] = [(100, 0xFFFFFF), (95, 0xF1EFFF), (90, 0xE0E0FF), (80, 0xBEC2FF), (70, 0x9DA3FF),
            (60, 0x7C84FF), (50, 0x5A64FF), (40, 0x343DFF), (30, 0x0000EF), (20, 0x0001AC), (10, 0x00006E), (0, 0x000000)]
        for (tone, argb) in expected { #expect(a1.argb(tone: tone) & 0xFF_FFFF == argb, "tone \(tone)") }
    }

    @Test func everyOnColourPairingMeetsContrastInAllSixSchemesForPerchGreenAndTheOtherSeeds() {
        for seed in testedSeeds {
            for dark in [false, true] {
                for level in contrastLevels {
                    let s = MaterialScheme.make(seed: DesignColour(hex: seed), dark: dark, contrast: level)
                    let label = "seed \(String(seed, radix: 16)) dark \(dark) \(level)"
                    for (on, under) in onColourPairs + surfaceTextPairs {
                        let ratio = Contrast.ratio(s[on], on: s[under])
                        #expect(ratio >= Contrast.minimumText, "\(label): \(on) on \(under) is \(ratio)")
                    }
                    let outline = Contrast.ratio(s[.outline], on: s[.surface])
                    #expect(outline >= 3, "\(label): outline on surface is \(outline)")
                }
            }
        }
    }

    @Test func higherContrastNeverLowersAPairing() {
        // The pairings each contrast level is meant to strengthen. On-container text is left out on purpose: at medium
        // and high the 2021 rules move each container to a mid tone so the container itself stands off the surface
        // (containers below), and the on-container text then meets at least 4.5 : 1 (tested above) rather than
        // growing. That is the reference implementation's behaviour, checked in schemesMatchTheReferenceImplementation.
        let containersOnSurface: [(MaterialRole, MaterialRole)] = [MaterialRole.primaryContainer, .secondaryContainer,
            .tertiaryContainer, .errorContainer].flatMap { [($0, MaterialRole.surface), ($0, .surfaceContainerLowest)] }
        let strengthened: [(MaterialRole, MaterialRole)] = [
            (.onPrimary, .primary), (.onSecondary, .secondary), (.onTertiary, .tertiary), (.onError, .error),
            (.onSurface, .surface), (.onSurfaceVariant, .surface), (.inverseOnSurface, .inverseSurface),
            (.outline, .surface), (.primary, .surface),
        ] + containersOnSurface
        for seed in testedSeeds {
            for dark in [false, true] {
                let schemes = contrastLevels.map { MaterialScheme.make(seed: DesignColour(hex: seed), dark: dark, contrast: $0) }
                for (on, under) in strengthened {
                    let ratios = schemes.map { Contrast.ratio($0[on], on: $0[under]) }
                    // A small allowance for 8-bit rounding of colours whose tone does not move.
                    #expect(ratios[1] >= ratios[0] - 0.01 && ratios[2] >= ratios[1] - 0.01,
                            "seed \(String(seed, radix: 16)) dark \(dark): \(on) on \(under) went \(ratios)")
                }
            }
        }
    }

    @Test func schemeIsDeterministic() {
        for seed in testedSeeds {
            let a = MaterialScheme.make(seed: DesignColour(hex: seed), dark: true, contrast: .medium)
            let b = MaterialScheme.make(seed: DesignColour(hex: seed), dark: true, contrast: .medium)
            #expect(a == b)
        }
    }

    @Test func allRolesPresent() {
        #expect(MaterialRole.allCases.count == 34)
        let s = MaterialScheme.make(seed: DesignColour(hex: 0x4BB04A), dark: false, contrast: .standard)
        for role in MaterialRole.allCases {
            let c = s[role]
            #expect(c.a == 1, "\(role)")
            #expect((0...1).contains(c.r) && (0...1).contains(c.g) && (0...1).contains(c.b), "\(role)")
        }
        #expect(hex(s[.scrim]) == 0x000000)
        #expect(hex(s[.shadow]) == 0x000000)
    }

    @Test func tonalSpotSchemesMatchTheReferenceImplementation() {
        for (seed, dark, level, expected) in tonalSpotReferenceSchemes {
            let s = MaterialScheme.make(seed: DesignColour(hex: seed), dark: dark, contrast: level, variant: .tonalSpot)
            let actual = MaterialRole.allCases.map { String(format: "%06x", hex(s[$0])) }.joined(separator: " ")
            #expect(actual == expected, "tonalSpot seed \(String(seed, radix: 16)) dark \(dark) \(level)")
        }
    }

    @Test func vividIsTheDefaultVariantAndTonalSpotIsDifferent() {
        #expect(MaterialVariant.allCases == [.vivid, .tonalSpot])
        var calmer = 0
        for seed in testedSeeds {
            let colour = DesignColour(hex: seed)
            for dark in [false, true] {
                let plain = MaterialScheme.make(seed: colour, dark: dark, contrast: .standard)
                #expect(plain == MaterialScheme.make(seed: colour, dark: dark, contrast: .standard, variant: .vivid))
                let spot = MaterialScheme.make(seed: colour, dark: dark, contrast: .standard, variant: .tonalSpot)
                #expect(plain != spot)
                // Tonal spot is the calmer of the two: never more colour in the accent. Where the sRGB gamut caps the
                // chroma at a tone both land on the same accent, so only some pairs are strictly calmer.
                #expect(chroma(spot[.primary]) <= chroma(plain[.primary]) + 0.01, "seed \(String(seed, radix: 16)) dark \(dark)")
                if chroma(spot[.primary]) < chroma(plain[.primary]) - 1 { calmer += 1 }
            }
        }
        #expect(calmer >= 4, "tonal spot should be visibly calmer for most seeds, was for \(calmer) of 10")
    }

    @Test func everyVariantMeetsContrastInAllSixSchemes() {
        for variant in MaterialVariant.allCases {
            for seed in testedSeeds {
                for dark in [false, true] {
                    for level in contrastLevels {
                        let s = MaterialScheme.make(seed: DesignColour(hex: seed), dark: dark, contrast: level, variant: variant)
                        let label = "\(variant) seed \(String(seed, radix: 16)) dark \(dark) \(level)"
                        for (on, under) in onColourPairs + surfaceTextPairs {
                            let ratio = Contrast.ratio(s[on], on: s[under])
                            #expect(ratio >= Contrast.minimumText, "\(label): \(on) on \(under) is \(ratio)")
                        }
                        #expect(Contrast.ratio(s[.outline], on: s[.surface]) >= 3, "\(label): outline on surface")
                    }
                }
            }
        }
    }

    @Test func aNonFiniteSeedChannelDoesNotTrap() {
        // DesignColour.argb used to convert a NaN channel straight to Int, which traps. A bad channel counts as zero.
        let bad = DesignColour(r: .nan, g: .infinity, b: -.infinity)
        for variant in MaterialVariant.allCases {
            let s = MaterialScheme.make(seed: bad, dark: true, contrast: .high, variant: variant)
            #expect(s[.primary].a == 1)
        }
        #expect(DesignColour(r: .nan, g: 0.5, b: 0.5).argb == DesignColour(r: 0, g: 0.5, b: 0.5).argb)
    }
}
