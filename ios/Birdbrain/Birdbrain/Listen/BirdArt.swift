import SwiftUI

/// The tree of voices' birds (DECISIONS.md #216), drawn in code: eight outlines (`BirdShape`) in a bird's own plumage
/// (`Plumage.painted`: 227 birds, those most often expected in the American Midwest and its visitors) or, for the
/// thousands of others, in the app's colour for the species (`SpeciesColor`).
nonisolated struct Plumage: Equatable, Sendable {
    var back: UInt32, breast: UInt32, head: UInt32, wing: UInt32
    var beak: UInt32 = 0x2A2A26
    var cheek: UInt32?, bib: UInt32?, mask: UInt32?
    var crest = false
    /// Against a songbird's size.
    var size: CGFloat = 1

    static func of(_ scientific: String) -> Plumage {
        if let p = painted[scientific] { return p }
        let c = SpeciesColor(scientificName: scientific)
        func mix(_ white: Double, _ dark: Double) -> UInt32 {
            func ch(_ v: Int) -> UInt32 { UInt32((Double(v) * (1 - white) + 255 * white) * (1 - dark)) }
            return ch(c.red) << 16 | ch(c.green) << 8 | ch(c.blue)
        }
        return Plumage(back: mix(0, 0), breast: mix(0.72, 0), head: mix(0, 0.12), wing: mix(0, 0.32))
    }

    /// Under BirdNET+ V3.0's scientific names (`TreeOfVoicesTests` checks each is in its list).
    static let painted: [String: Plumage] = [
        "Acanthis flammea": .init(back: 0x9A7F68, breast: 0xF3E3DC, head: 0xC93A3F, wing: 0x6F5A4A, beak: 0xE8C45A, bib: 0x2A2220, size: 0.88),
        "Accipiter striatus": .init(back: 0x5F7386, breast: 0xE9BFA2, head: 0x55677A, wing: 0x4E6072, beak: 0x3B3A36, size: 0.85),
        "Actitis macularius": .init(back: 0x9A8466, breast: 0xF6F1E8, head: 0x8E785C, wing: 0x7E6A50, beak: 0xE0964A, size: 0.85),
        "Agelaius phoeniceus": .init(back: 0x23211F, breast: 0x2B2826, head: 0x23211F, wing: 0xC8322B),
        "Aix sponsa": .init(back: 0x5A4A44, breast: 0x9A4A3A, head: 0x1F5C48, wing: 0x34405F, beak: 0xD8503A),
        "Ammodramus savannarum": .init(back: 0x9A7F5E, breast: 0xEBCFA0, head: 0x7E6448, wing: 0x6E5840, size: 0.85),
        "Anas acuta": .init(back: 0xA5A29C, breast: 0xFAF7F1, head: 0x6B4430, wing: 0x7F7C77),
        "Anas crecca": .init(back: 0x8F8E8B, breast: 0xD9C3A4, head: 0x9A4E2C, wing: 0x5D7F5A),
        "Anas platyrhynchos": .init(back: 0x9A9184, breast: 0x7A4A32, head: 0x1F6B4A, wing: 0x7D766B, beak: 0xE0B52E),
        "Anser albifrons": .init(back: 0x8A7360, breast: 0xBFA98F, head: 0x7A6452, wing: 0x675443, beak: 0xE8956C, size: 1.1),
        "Anser caerulescens": .init(back: 0xF6F4EF, breast: 0xFBFAF7, head: 0xF6F4EF, wing: 0x2C2B2B, beak: 0xE58F84, size: 1.1),
        "Anser rossii": .init(back: 0xF8F6F2, breast: 0xFCFBF9, head: 0xF8F6F2, wing: 0x2C2B2B, beak: 0xE58F84, size: 0.98),
        "Anthus rubescens": .init(back: 0x85796A, breast: 0xEED9B8, head: 0x80756A, wing: 0x665C50, size: 0.9),
        "Antigone canadensis": .init(back: 0x9CA0A2, breast: 0xB3B5B4, head: 0xB8483E, wing: 0x868A8C, size: 1.3),
        "Aquila chrysaetos": .init(back: 0x5A402C, breast: 0x664A34, head: 0xA8743A, wing: 0x463122, beak: 0x3B3A36, size: 1.12),
        "Archilochus colubris": .init(back: 0x3F8F5C, breast: 0xEDEDE6, head: 0x3F8F5C, wing: 0x4A5650, bib: 0xC8283C, size: 0.68),
        "Ardea alba": .init(back: 0xF6F5F0, breast: 0xFBFAF7, head: 0xF6F5F0, wing: 0xE4E2DA, beak: 0xF0B62E, size: 1.2),
        "Ardea herodias": .init(back: 0x7F93A3, breast: 0xC9D0D3, head: 0xE4E8E8, wing: 0x5E7282, beak: 0xD9A23A, size: 1.25),
        "Asio flammeus": .init(back: 0xB08E66, breast: 0xE8D3AC, head: 0xD8BE94, wing: 0x7C6144),
        "Astur cooperii": .init(back: 0x5F7386, breast: 0xE6B797, head: 0x4C5A69, wing: 0x4E6072, beak: 0x3B3A36, size: 0.95),
        "Aythya affinis": .init(back: 0xB4B6B5, breast: 0x26262A, head: 0x26323A, wing: 0x6F7274, beak: 0x8FA9C2),
        "Aythya americana": .init(back: 0x9CA0A2, breast: 0x2A2828, head: 0xA5442A, wing: 0x7F8486, beak: 0x9DB4C6),
        "Aythya collaris": .init(back: 0x26262A, breast: 0xC9CACB, head: 0x2C2438, wing: 0x1C1C20, beak: 0x9AAAB8),
        "Aythya marila": .init(back: 0xBCBEBE, breast: 0x24262A, head: 0x1F4034, wing: 0x7A7E80, beak: 0x8FA9C2),
        "Aythya valisineria": .init(back: 0xE6E4DE, breast: 0x26262A, head: 0x8E3B26, wing: 0xCFCCC4),
        "Baeolophus bicolor": .init(back: 0x8794A0, breast: 0xEFE6DC, head: 0x8794A0, wing: 0x6A7782, crest: true),
        "Bartramia longicauda": .init(back: 0x9A8058, breast: 0xF3E9D4, head: 0xA88E66, wing: 0x725E42, beak: 0xE0B84A),
        "Bombycilla cedrorum": .init(back: 0xA98867, breast: 0xE6D08C, head: 0xB08A66, wing: 0x6F6A6C, mask: 0x1F1B1A, crest: true),
        "Botaurus lentiginosus": .init(back: 0x9A7648, breast: 0xEAD6AE, head: 0x94703F, wing: 0x6E5434, beak: 0xC8B04A, size: 1.1),
        "Branta canadensis": .init(back: 0x7A6552, breast: 0xD8C9B4, head: 0x1D1C1B, wing: 0x5F4E40, cheek: 0xF5F1EA, size: 1.2),
        "Branta hutchinsii": .init(back: 0x7A6552, breast: 0xC9B79F, head: 0x1D1C1B, wing: 0x5F4E40, cheek: 0xF5F1EA),
        "Bubo scandiacus": .init(back: 0xF6F4EE, breast: 0xFCFBF8, head: 0xF8F6F1, wing: 0xE2DED4, size: 1.08),
        "Bubo virginianus": .init(back: 0x7B624C, breast: 0xD6BE9C, head: 0xB98A5C, wing: 0x5B4736),
        "Bucephala albeola": .init(back: 0x2A2A2E, breast: 0xFAF8F4, head: 0xF4F2EE, wing: 0x26262A, beak: 0x8FA0AC),
        "Bucephala clangula": .init(back: 0x2A2A2E, breast: 0xFAF8F4, head: 0x1E4A3C, wing: 0x26262A),
        "Buteo jamaicensis": .init(back: 0x6A4A36, breast: 0xF0E2CC, head: 0x7A543C, wing: 0x4D3527, beak: 0x3B3A36),
        "Buteo lagopus": .init(back: 0x6B5646, breast: 0xE9DCC8, head: 0xE2D3BB, wing: 0x4C3B30, beak: 0x3B3A36),
        "Buteo lineatus": .init(back: 0x6A4636, breast: 0xE39A6B, head: 0xB9582F, wing: 0x4A3329, beak: 0x3B3A36),
        "Buteo platypterus": .init(back: 0x6B4C3A, breast: 0xD9A27E, head: 0x7A5743, wing: 0x523A2D, beak: 0x3B3A36, size: 0.95),
        "Butorides virescens": .init(back: 0x3F5F58, breast: 0x8E4A36, head: 0x2B3F3E, wing: 0x33504A, size: 0.9),
        "Calcarius lapponicus": .init(back: 0x94704F, breast: 0xF4EEE3, head: 0x26211E, wing: 0x75563B, beak: 0xE9C24A, size: 0.92),
        "Calidris bairdii": .init(back: 0xA08C70, breast: 0xF6F0E4, head: 0xA8926E, wing: 0x76664E, size: 0.84),
        "Calidris fuscicollis": .init(back: 0x94846E, breast: 0xF8F5EF, head: 0x968874, wing: 0x6E6152, size: 0.84),
        "Calidris himantopus": .init(back: 0x8E8674, breast: 0xE2DACA, head: 0x8E8272, wing: 0x6A6456, cheek: 0xB0603A, size: 0.92),
        "Calidris melanotos": .init(back: 0x8E7354, breast: 0xF6F1E6, head: 0x927858, wing: 0x6A543E, bib: 0xB59A78, size: 0.9),
        "Calidris minutilla": .init(back: 0x8E7458, breast: 0xF5EFE4, head: 0x94795C, wing: 0x6A5542, size: 0.8),
        "Calidris pusilla": .init(back: 0x9A8A76, breast: 0xF8F5EE, head: 0x9A8C7A, wing: 0x76695A, size: 0.8),
        "Cardellina pusilla": .init(back: 0x8C9640, breast: 0xF4DE3A, head: 0x1E1E20, wing: 0x788238, cheek: 0xF4DE3A, size: 0.78),
        "Cardinalis cardinalis": .init(back: 0xC62F33, breast: 0xDC4040, head: 0xC62F33, wing: 0x93242A, beak: 0xF08A3C, mask: 0x231A1A, crest: true),
        "Cathartes aura": .init(back: 0x3A302B, breast: 0x4A3D36, head: 0xB9433C, wing: 0x2B2320, beak: 0xEADFCB),
        "Catharus fuscescens": .init(back: 0xB0703E, breast: 0xF7EFE2, head: 0xA86C3E, wing: 0x965C32, size: 0.95),
        "Catharus guttatus": .init(back: 0x9A7A5E, breast: 0xF4ECDD, head: 0x8E7056, wing: 0xA5562F, size: 0.95),
        "Catharus minimus": .init(back: 0x857D6A, breast: 0xF2EEE4, head: 0x80796A, wing: 0x6E6758, size: 0.95),
        "Catharus ustulatus": .init(back: 0x8A7A5E, breast: 0xF4E8D2, head: 0x85765C, wing: 0x75664C, size: 0.95),
        "Centronyx henslowii": .init(back: 0x8A5A3A, breast: 0xEBD8B2, head: 0x8E8A58, wing: 0x6E4830, size: 0.82),
        "Certhia americana": .init(back: 0x8A6A4E, breast: 0xF7F4EE, head: 0x7E6046, wing: 0x6B513B, size: 0.8),
        "Chaetura pelagica": .init(back: 0x5A524C, breast: 0x8E857C, head: 0x4F4843, wing: 0x3E3834, size: 0.8),
        "Charadrius semipalmatus": .init(back: 0x9A8468, breast: 0xFAF8F3, head: 0x8E785E, wing: 0x7C6A54, beak: 0xE8923A, mask: 0x1E1C1C, size: 0.85),
        "Charadrius vociferus": .init(back: 0x9A7452, breast: 0xF7F2EA, head: 0x8C6848, wing: 0x7C5B3F, bib: 0x26201D, size: 0.9),
        "Chlidonias niger": .init(back: 0x6E767E, breast: 0x26262A, head: 0x1C1C20, wing: 0x808890, size: 0.85),
        "Chondestes grammacus": .init(back: 0x9A8268, breast: 0xF4EFE6, head: 0x8E4A2C, wing: 0x76624C, cheek: 0xF6EFE2, size: 0.95),
        "Chordeiles minor": .init(back: 0x6E655C, breast: 0xB9AEA0, head: 0x645B53, wing: 0x4D463F),
        "Chroicocephalus philadelphia": .init(back: 0xB8C0C6, breast: 0xFAFAF8, head: 0x26262A, wing: 0xA6B0B8, size: 0.95),
        "Circus hudsonius": .init(back: 0xA9B2B8, breast: 0xF0EFEB, head: 0xA9B2B8, wing: 0x8B959C, beak: 0x3B3A36),
        "Cistothorus palustris": .init(back: 0x8A5E3A, breast: 0xF1E3CC, head: 0x5A3E2A, wing: 0x64432C, size: 0.78),
        "Cistothorus stellaris": .init(back: 0xA07A50, breast: 0xF2DDB8, head: 0x8E6A46, wing: 0x6E5036, size: 0.76),
        "Coccyzus americanus": .init(back: 0x8E7A66, breast: 0xF8F6F1, head: 0x86725F, wing: 0x9C6A48, size: 1.05),
        "Coccyzus erythropthalmus": .init(back: 0x94806A, breast: 0xF6F3EC, head: 0x8E7A66, wing: 0x84705C, size: 1.05),
        "Colaptes auratus": .init(back: 0xA98C6A, breast: 0xE8D6B8, head: 0x9AA0A3, wing: 0x7D644A, cheek: 0xCFA98A, bib: 0x26211E),
        "Colinus virginianus": .init(back: 0x8E5E3E, breast: 0xE5D3BA, head: 0x5A3C2A, wing: 0x744A30, cheek: 0xF4ECDF),
        "Columba livia": .init(back: 0x8E9BAA, breast: 0x8C7F93, head: 0x5B6B7D, wing: 0x6F7E8F, size: 1.05),
        "Contopus cooperi": .init(back: 0x6E6A5E, breast: 0xF2EEE0, head: 0x646056, wing: 0x524E46, size: 0.98),
        "Contopus virens": .init(back: 0x6B6C64, breast: 0xD3D1C6, head: 0x5C5D57, wing: 0x50514C, size: 0.88),
        "Corthylio calendula": .init(back: 0x8F9468, breast: 0xDCDCC0, head: 0x8F9468, wing: 0x5F6248, size: 0.76),
        "Corvus brachyrhynchos": .init(back: 0x24262B, breast: 0x2E3138, head: 0x24262B, wing: 0x16181C, beak: 0x111214, size: 1.18),
        "Cyanocitta cristata": .init(back: 0x4B7FC4, breast: 0xE7EBEE, head: 0x4B7FC4, wing: 0x2C5A9E, cheek: 0xE7EBEE, crest: true, size: 1.05),
        "Cygnus buccinator": .init(back: 0xF6F4EF, breast: 0xFBFAF7, head: 0xF6F4EF, wing: 0xE6E2D9, beak: 0x1C1C1C, size: 1.35),
        "Dolichonyx oryzivorus": .init(back: 0x1F1E1F, breast: 0x262425, head: 0xEBD58E, wing: 0xF0EDE6),
        "Dryobates pubescens": .init(back: 0x26262A, breast: 0xF3EFE8, head: 0x26262A, wing: 0x3A3A3F, cheek: 0xF6F3EE, size: 0.92),
        "Dryocopus pileatus": .init(back: 0x1F1F22, breast: 0x2B2B2F, head: 0xCE2F2A, wing: 0x1A1A1D, cheek: 0xF6F2EC, crest: true, size: 1.2),
        "Dumetella carolinensis": .init(back: 0x6E757C, breast: 0x8E959B, head: 0x2A2D31, wing: 0x565D64),
        "Empidonax alnorum": .init(back: 0x828060, breast: 0xEFEBD6, head: 0x7C7A60, wing: 0x5A5846, size: 0.84),
        "Empidonax flaviventris": .init(back: 0x848C4A, breast: 0xE8E08A, head: 0x808848, wing: 0x5E6240, size: 0.8),
        "Empidonax minimus": .init(back: 0x8A8A78, breast: 0xEFEDDD, head: 0x84847A, wing: 0x5E5E54, size: 0.82),
        "Empidonax traillii": .init(back: 0x86805E, breast: 0xEFEAD4, head: 0x807A5E, wing: 0x5C5844, size: 0.84),
        "Empidonax virescens": .init(back: 0x7E8A58, breast: 0xEFEDCE, head: 0x7E8A5E, wing: 0x5A6048, size: 0.84),
        "Eremophila alpestris": .init(back: 0xB08E6E, breast: 0xF6EFE2, head: 0xE9CE6A, wing: 0x8E6E52, bib: 0x26201C, mask: 0x26201C, size: 0.9),
        "Euphagus carolinus": .init(back: 0x2B2A2C, breast: 0x3A3533, head: 0x2B2A2C, wing: 0x1E1D1F),
        "Euphagus cyanocephalus": .init(back: 0x26303A, breast: 0x2F3B44, head: 0x2E2A44, wing: 0x1D242C),
        "Falco columbarius": .init(back: 0x5C6E82, breast: 0xE3C9A8, head: 0x5C6E82, wing: 0x47576A, beak: 0x4A5260, size: 0.82),
        "Falco peregrinus": .init(back: 0x55646F, breast: 0xEFE6DA, head: 0x2C333B, wing: 0x414E58, beak: 0x4A5260, size: 0.95),
        "Falco sparverius": .init(back: 0xB9683C, breast: 0xEBCFA9, head: 0x6B8299, wing: 0x5F7A94, size: 0.85),
        "Fulica americana": .init(back: 0x3E4347, breast: 0x4A5055, head: 0x23262A, wing: 0x33383C, beak: 0xF3EEE4),
        "Gallinago delicata": .init(back: 0x85684C, breast: 0xF1E9DB, head: 0x7A5E44, wing: 0x664E38, size: 0.95),
        "Gallus gallus": .init(back: 0xA8552A, breast: 0x3A2A26, head: 0xD9772E, wing: 0x3B4A3E, beak: 0xE0B458, mask: 0xC8322B, size: 1.15),
        "Gavia immer": .init(back: 0x26282C, breast: 0xF8F7F3, head: 0x16221E, wing: 0x34373C, size: 1.15),
        "Geothlypis formosa": .init(back: 0x7A8A3E, breast: 0xF4DA32, head: 0x7E8C3E, wing: 0x6C7A38, mask: 0x1E1E1E, size: 0.84),
        "Geothlypis trichas": .init(back: 0x8F8C4C, breast: 0xF3DB4A, head: 0x8F8C4C, wing: 0x747240, mask: 0x201E1C, size: 0.82),
        "Haemorhous mexicanus": .init(back: 0x8A7565, breast: 0xE2CDB9, head: 0xCF4A42, wing: 0x6B594C),
        "Haemorhous purpureus": .init(back: 0xA5566B, breast: 0xE6B9C0, head: 0xA63A5C, wing: 0x7C4A55),
        "Haliaeetus leucocephalus": .init(back: 0x4A3428, breast: 0x4A3428, head: 0xF7F4EC, wing: 0x33241C, beak: 0xE9B62E, size: 1.1),
        "Hirundo rustica": .init(back: 0x2F4A86, breast: 0xE6B484, head: 0x2F4A86, wing: 0x22356A, bib: 0xB3512F, size: 0.92),
        "Hydroprogne caspia": .init(back: 0xBCC4CA, breast: 0xFCFCFA, head: 0x1C1C20, wing: 0xA6B0B8, beak: 0xD8382A, size: 1.15),
        "Hylocichla mustelina": .init(back: 0xA4673B, breast: 0xF7EAD8, head: 0xB06C3A, wing: 0x86512C),
        "Icteria virens": .init(back: 0x7C8450, breast: 0xF5CC2E, head: 0x747E58, wing: 0x687044, size: 1.05),
        "Icterus galbula": .init(back: 0xF08A1F, breast: 0xF9A531, head: 0x1C1B1B, wing: 0x1C1B1B, beak: 0x55606A),
        "Icterus spurius": .init(back: 0x26211F, breast: 0xA04A26, head: 0x26211F, wing: 0x3A2E2A),
        "Junco hyemalis": .init(back: 0x585F68, breast: 0xF2F0EC, head: 0x4B5159, wing: 0x474D55, beak: 0xF0B9AC, size: 0.95),
        "Lanius borealis": .init(back: 0xA9AFB5, breast: 0xF3F0EA, head: 0xA9AFB5, wing: 0x26262A, mask: 0x1C1B1C),
        "Lanius ludovicianus": .init(back: 0x9AA1A8, breast: 0xF4F2EE, head: 0x9AA1A8, wing: 0x26262A, mask: 0x1C1B1C),
        "Larus delawarensis": .init(back: 0xB9C2CA, breast: 0xFAFAF7, head: 0xFAFAF7, wing: 0xA2ADB8, beak: 0xE9C23E, size: 1.05),
        "Larus smithsonianus": .init(back: 0xAAB4BD, breast: 0xFAFAF7, head: 0xFAFAF7, wing: 0x939FAA, beak: 0xE9B93E, size: 1.12),
        "Leiothlypis celata": .init(back: 0x8E9450, breast: 0xD8CE72, head: 0x8A9062, wing: 0x767C44, size: 0.8),
        "Leiothlypis peregrina": .init(back: 0x8A9A4E, breast: 0xF5F3EC, head: 0x8F9AA2, wing: 0x75853F, size: 0.8),
        "Leiothlypis ruficapilla": .init(back: 0x7F8F4A, breast: 0xF2D84A, head: 0x8E9AA2, wing: 0x6E7D42, size: 0.8),
        "Leuconotopicus villosus": .init(back: 0x26262A, breast: 0xF3EFE8, head: 0x26262A, wing: 0x3A3A3F, cheek: 0xF6F3EE),
        "Leucophaeus pipixcan": .init(back: 0x76828C, breast: 0xF9F4F2, head: 0x242428, wing: 0x66727C, beak: 0xB8402E),
        "Limnodromus scolopaceus": .init(back: 0x8A6E50, breast: 0xC8744A, head: 0x96745A, wing: 0x66503C),
        "Lophodytes cucullatus": .init(back: 0x2A2626, breast: 0xB0683C, head: 0xF4F2EC, wing: 0x26262A),
        "Loxia curvirostra": .init(back: 0xB5432F, breast: 0xC9553C, head: 0xB5432F, wing: 0x4B3630),
        "Mareca americana": .init(back: 0xB08672, breast: 0xC79A84, head: 0xE9E4D6, wing: 0x8E6B5A, beak: 0x8FA6B8),
        "Mareca strepera": .init(back: 0x8C857D, breast: 0xA59D93, head: 0x9A836C, wing: 0x6D665E),
        "Megaceryle alcyon": .init(back: 0x5F88A8, breast: 0xF1EFEA, head: 0x5F88A8, wing: 0x45708F, crest: true, size: 1.05),
        "Megascops asio": .init(back: 0x8E8A86, breast: 0xCFCAC4, head: 0xA39F9A, wing: 0x65615D, size: 0.8),
        "Melanerpes carolinus": .init(back: 0x55504C, breast: 0xE6D8C6, head: 0xD2452F, wing: 0x2F2C2A, cheek: 0xE6D8C6),
        "Melanerpes erythrocephalus": .init(back: 0x22242A, breast: 0xF6F3EE, head: 0xC02B2B, wing: 0x22242A),
        "Meleagris gallopavo": .init(back: 0x4E3B30, breast: 0x5E4638, head: 0x8FA3B5, wing: 0x3A2B23, beak: 0xD9C08A, size: 1.25),
        "Melospiza georgiana": .init(back: 0x85573A, breast: 0xC9C3BA, head: 0x94502E, wing: 0x6A4229, size: 0.9),
        "Melospiza lincolnii": .init(back: 0x8D7358, breast: 0xEBDCC2, head: 0x7F6A55, wing: 0x6D563F, size: 0.88),
        "Melospiza melodia": .init(back: 0x8D6B50, breast: 0xEDE3D3, head: 0x7B5940, wing: 0x6D4F3A, cheek: 0xB6A08A),
        "Mergus merganser": .init(back: 0x33363A, breast: 0xFAF6F0, head: 0x1F4F40, wing: 0x26282B, beak: 0xD2452F),
        "Mergus serrator": .init(back: 0x3A3C3E, breast: 0xD8B79A, head: 0x1F4A3A, wing: 0x6A6E70, beak: 0xC8402E, crest: true),
        "Mimus polyglottos": .init(back: 0x9BA0A4, breast: 0xE9E8E5, head: 0x9BA0A4, wing: 0x5A5F64),
        "Mniotilta varia": .init(back: 0x3A3A3C, breast: 0xF7F6F2, head: 0x1E1E20, wing: 0x56585A, cheek: 0xFFFFFF, size: 0.8),
        "Molothrus ater": .init(back: 0x24272B, breast: 0x2C3035, head: 0x5E4433, wing: 0x1A1C1F),
        "Myiarchus crinitus": .init(back: 0x7E7A5E, breast: 0xF0DA6E, head: 0x6F6A5A, wing: 0xA5633A, crest: true),
        "Nannus hiemalis": .init(back: 0x85573A, breast: 0xA87652, head: 0x7A4E34, wing: 0x6A442D, size: 0.76),
        "Oxyura jamaicensis": .init(back: 0xA5512F, breast: 0xB9653E, head: 0x26221F, wing: 0x85401F, beak: 0x6FB1DE),
        "Pandion haliaetus": .init(back: 0x5B4638, breast: 0xFAF6EF, head: 0xF5F0E6, wing: 0x443329, beak: 0x2A2A28),
        "Parkesia motacilla": .init(back: 0x6A5644, breast: 0xF8F2E6, head: 0x5E4C3C, wing: 0x54443A, cheek: 0xFBF9F4, size: 0.88),
        "Parkesia noveboracensis": .init(back: 0x6A5A44, breast: 0xF0E6BE, head: 0x5E4F3C, wing: 0x54463A, size: 0.86),
        "Passer domesticus": .init(back: 0x99694A, breast: 0xCFC6BB, head: 0x7E7B78, wing: 0x7A4E34, cheek: 0xEDE8E1, bib: 0x24201E),
        "Passerculus sandwichensis": .init(back: 0x9A7B5E, breast: 0xF4EEE3, head: 0x8E7050, wing: 0x765B42, cheek: 0xE6D27A, size: 0.88),
        "Passerella iliaca": .init(back: 0xA5532F, breast: 0xEBDDCD, head: 0x9A5638, wing: 0x8A4125),
        "Passerina caerulea": .init(back: 0x2F57A6, breast: 0x3C68BC, head: 0x2C50A0, wing: 0x8E4A2A, beak: 0x9AA0A6),
        "Passerina cyanea": .init(back: 0x2F6FD0, breast: 0x4A8AE2, head: 0x2A56B8, wing: 0x274A8E, size: 0.92),
        "Petrochelidon pyrrhonota": .init(back: 0x34466A, breast: 0xEBDCC6, head: 0x34466A, wing: 0x4A4644, bib: 0xA04A2C, size: 0.85),
        "Phalaropus tricolor": .init(back: 0x9AA0A4, breast: 0xF6EBDF, head: 0xC4CACE, wing: 0x7E8488, mask: 0x3A2620, size: 0.92),
        "Phasianus colchicus": .init(back: 0x9C5A2C, breast: 0xB2672F, head: 0x1F5A4C, wing: 0x7C4623, beak: 0xE5D7B0, mask: 0xC8322B, size: 1.15),
        "Pheucticus ludovicianus": .init(back: 0x201F20, breast: 0xF5F1EB, head: 0x201F20, wing: 0x2D2C2D, beak: 0xEFE2CC, bib: 0xD9324A),
        "Pipilo erythrophthalmus": .init(back: 0x201F20, breast: 0xB8592E, head: 0x201F20, wing: 0x2C2A2A),
        "Piranga olivacea": .init(back: 0xD8262A, breast: 0xE8393A, head: 0xD8262A, wing: 0x1D1B1C, beak: 0xD9C9A8),
        "Piranga rubra": .init(back: 0xCF3A34, breast: 0xDE4A40, head: 0xCF3A34, wing: 0xA92E2C, beak: 0xE4D2A4),
        "Plectrophenax nivalis": .init(back: 0x3A3836, breast: 0xFCFBF8, head: 0xF6EDE0, wing: 0x242220, beak: 0xE8B84A, size: 0.95),
        "Pluvialis dominica": .init(back: 0xA08A4E, breast: 0x1E1C1C, head: 0x8E7A48, wing: 0x7E6C40, cheek: 0xFAF9F5),
        "Podiceps auritus": .init(back: 0x3A3634, breast: 0xA8482A, head: 0x1E1C1C, wing: 0x34302E, cheek: 0xEDB83A, size: 0.9),
        "Podilymbus podiceps": .init(back: 0x7B6653, breast: 0xB8A48E, head: 0x6A5644, wing: 0x5E4D3E, beak: 0xD8D4CB),
        "Poecile atricapillus": .init(back: 0x8D968F, breast: 0xF2DCC0, head: 0x1B1D1C, wing: 0x5F6A66, cheek: 0xFFFFFF, bib: 0x1B1D1C, size: 0.92),
        "Poecile carolinensis": .init(back: 0x8D968F, breast: 0xF2DCC0, head: 0x1B1D1C, wing: 0x5F6A66, cheek: 0xFFFFFF, bib: 0x1B1D1C, size: 0.92),
        "Polioptila caerulea": .init(back: 0x7F98B8, breast: 0xF2F3F3, head: 0x7F98B8, wing: 0x5A6A7E, size: 0.74),
        "Pooecetes gramineus": .init(back: 0x9B8268, breast: 0xF2EBE0, head: 0x8D7459, wing: 0x7A644D),
        "Porzana carolina": .init(back: 0x7E6240, breast: 0x8E98A0, head: 0x7A6A54, wing: 0x5E4A34, beak: 0xF0C83A, mask: 0x1E1C1C, size: 0.88),
        "Progne subis": .init(back: 0x2B2F63, breast: 0x33386E, head: 0x2B2F63, wing: 0x1E2148),
        "Protonotaria citrea": .init(back: 0x8A963E, breast: 0xF6C41E, head: 0xF6C41E, wing: 0x7A8A9A, size: 0.88),
        "Quiscalus mexicanus": .init(back: 0x22243A, breast: 0x26283E, head: 0x2C2A4A, wing: 0x1C1D2C, size: 1.15),
        "Quiscalus quiscula": .init(back: 0x3B3437, breast: 0x4A3F3C, head: 0x2A3F66, wing: 0x2A2528, size: 1.08),
        "Recurvirostra americana": .init(back: 0x2A2826, breast: 0xFCFBF8, head: 0xE0A678, wing: 0xF4F2EE, size: 1.05),
        "Regulus satrapa": .init(back: 0x8E9468, breast: 0xE3E2D2, head: 0xF0BE2E, wing: 0x5C6048, cheek: 0xF4F2EA, size: 0.76),
        "Riparia riparia": .init(back: 0x94806A, breast: 0xF7F3EC, head: 0x8A7762, wing: 0x6E5D4C, bib: 0x94806A, size: 0.8),
        "Sayornis phoebe": .init(back: 0x6F6A62, breast: 0xEFEBDD, head: 0x4A463F, wing: 0x5A554E, size: 0.92),
        "Scolopax minor": .init(back: 0x8E7052, breast: 0xD8A06A, head: 0xA88660, wing: 0x6A523E, beak: 0xC4A084, size: 0.95),
        "Seiurus aurocapilla": .init(back: 0x7F7A4C, breast: 0xF6F2E8, head: 0xB87A3A, wing: 0x68643F, size: 0.86),
        "Setophaga aestiva": .init(back: 0xD6C23A, breast: 0xF6DC46, head: 0xEBD03C, wing: 0xA89A34, size: 0.82),
        "Setophaga americana": .init(back: 0x6F8FB0, breast: 0xF4DA4A, head: 0x6F8FB0, wing: 0x4F6C8A, size: 0.8),
        "Setophaga castanea": .init(back: 0x6E6A5E, breast: 0xF3E6CE, head: 0x8A3E26, wing: 0x56544E, mask: 0x1E1C1C, size: 0.82),
        "Setophaga coronata": .init(back: 0x5D6E82, breast: 0xF6F4EF, head: 0x4B5A6C, wing: 0x3F4B5A, cheek: 0xF0D23E, size: 0.84),
        "Setophaga dominica": .init(back: 0x7E8890, breast: 0xF9F7F2, head: 0x6E7880, wing: 0x666E76, bib: 0xF2CC2A, mask: 0x1E1E20, size: 0.8),
        "Setophaga fusca": .init(back: 0x2A2A2C, breast: 0xF6B04A, head: 0xF0822A, wing: 0x38383A, mask: 0x1E1E20, size: 0.8),
        "Setophaga magnolia": .init(back: 0x3A3C40, breast: 0xF4DC3E, head: 0x7E8E9E, wing: 0x3E4044, mask: 0x1E1E20, size: 0.8),
        "Setophaga palmarum": .init(back: 0x8A8048, breast: 0xEFD95E, head: 0xA5542E, wing: 0x6E6640, size: 0.82),
        "Setophaga pensylvanica": .init(back: 0x8A8C5A, breast: 0xF9F7F2, head: 0xE8CE3A, wing: 0x5A5C50, mask: 0x26221F, size: 0.8),
        "Setophaga ruticilla": .init(back: 0x1F1E20, breast: 0xF6F2EC, head: 0x1F1E20, wing: 0xE8792F, size: 0.82),
        "Setophaga striata": .init(back: 0x7E8288, breast: 0xF8F7F3, head: 0x1C1C1E, wing: 0x5E6268, cheek: 0xFFFFFF, size: 0.82),
        "Setophaga tigrina": .init(back: 0x7E8446, breast: 0xF2D83A, head: 0x5E6038, wing: 0x6A6E48, cheek: 0xB8602E, size: 0.8),
        "Setophaga virens": .init(back: 0x86963E, breast: 0xF7F5E8, head: 0xEED23A, wing: 0x5A5E58, bib: 0x1E1E1E, size: 0.8),
        "Sialia sialis": .init(back: 0x3D6FC6, breast: 0xD0713F, head: 0x3D6FC6, wing: 0x2B539C),
        "Sitta canadensis": .init(back: 0x73889F, breast: 0xD98F5C, head: 0x20252E, wing: 0x566A80, cheek: 0xF6F4EF, size: 0.84),
        "Sitta carolinensis": .init(back: 0x7D93AB, breast: 0xF6F4EF, head: 0x20252E, wing: 0x566A80, cheek: 0xF6F4EF, size: 0.95),
        "Spatula clypeata": .init(back: 0x4E4A47, breast: 0xB5562E, head: 0x1F5C48, wing: 0x7FA3C0, beak: 0x2A2A2A),
        "Spatula discors": .init(back: 0x8E7660, breast: 0xB79A7C, head: 0x5F7488, wing: 0x7FA3C0),
        "Sphyrapicus varius": .init(back: 0x3A3836, breast: 0xEFE5BE, head: 0xC8322B, wing: 0x2A2827, cheek: 0xF4EFE4),
        "Spinus pinus": .init(back: 0x9C8468, breast: 0xE9DFC9, head: 0x8E7458, wing: 0x6A5742, size: 0.88),
        "Spinus tristis": .init(back: 0xE8C22C, breast: 0xF5D84A, head: 0xE8C22C, wing: 0x23211C, beak: 0xE99A4E, mask: 0x23211C, size: 0.9),
        "Spiza americana": .init(back: 0x97795C, breast: 0xF0D650, head: 0x8C8F88, wing: 0x9A5432, bib: 0x26211E),
        "Spizella pallida": .init(back: 0xA08C6A, breast: 0xF3EDE0, head: 0xA88F68, wing: 0x76644C, cheek: 0xC4A878, size: 0.85),
        "Spizella passerina": .init(back: 0x9A7352, breast: 0xDCD8D1, head: 0xA8502C, wing: 0x7A573C, cheek: 0xE9E5DE, size: 0.92),
        "Spizella pusilla": .init(back: 0xA97A5A, breast: 0xE6D9CC, head: 0xB77654, wing: 0x86603F, beak: 0xE8A08A, size: 0.88),
        "Spizelloides arborea": .init(back: 0x9C7455, breast: 0xDDD6CC, head: 0xA85A35, wing: 0x7C5A3E, size: 0.9),
        "Stelgidopteryx serripennis": .init(back: 0xA08A74, breast: 0xEDE6DC, head: 0x957F6A, wing: 0x7A6856, size: 0.85),
        "Sterna forsteri": .init(back: 0xC4CCD2, breast: 0xFAFAF8, head: 0x1E1E22, wing: 0xAEB8C0, beak: 0xE57A2E),
        "Streptopelia decaocto": .init(back: 0xC3B3A3, breast: 0xDCCFC2, head: 0xD3C5B8, wing: 0xA39484, size: 1.05),
        "Strix varia": .init(back: 0x8A7160, breast: 0xE8D9C4, head: 0xD9C7B2, wing: 0x6B5546),
        "Sturnella magna": .init(back: 0xA58862, breast: 0xF3D23C, head: 0x9A7C58, wing: 0x846A4A, bib: 0x26201C),
        "Sturnella neglecta": .init(back: 0xA58862, breast: 0xF3D23C, head: 0x9A7C58, wing: 0x846A4A, bib: 0x26201C),
        "Sturnus vulgaris": .init(back: 0x2C3440, breast: 0x37424A, head: 0x2A2B3C, wing: 0x4A3F36, beak: 0xE6C23A),
        "Tachycineta bicolor": .init(back: 0x2F7C9C, breast: 0xF7F6F2, head: 0x2F7C9C, wing: 0x29495F, size: 0.92),
        "Thryothorus ludovicianus": .init(back: 0xA35B32, breast: 0xE9BE8A, head: 0x97522C, wing: 0x7E4324, cheek: 0xF4E7D2, size: 0.9),
        "Toxostoma rufum": .init(back: 0xB0603A, breast: 0xF3E6D3, head: 0xA85834, wing: 0x8E4A2B, size: 1.08),
        "Tringa flavipes": .init(back: 0x8C8780, breast: 0xF6F4EF, head: 0xA29C94, wing: 0x746F69, size: 0.9),
        "Tringa melanoleuca": .init(back: 0x8C8780, breast: 0xF6F4EF, head: 0xA29C94, wing: 0x746F69),
        "Tringa solitaria": .init(back: 0x5E5A4E, breast: 0xF6F3EC, head: 0x66625A, wing: 0x4A473E),
        "Troglodytes aedon": .init(back: 0x937256, breast: 0xCDB9A1, head: 0x876750, wing: 0x74583F, size: 0.8),
        "Turdus migratorius": .init(back: 0x6B5E57, breast: 0xD9622B, head: 0x2F2A28, wing: 0x4D433E, beak: 0xE9B23A, size: 1.05),
        "Tyrannus tyrannus": .init(back: 0x33373D, breast: 0xF8F6F2, head: 0x1E2024, wing: 0x2A2D32),
        "Tyrannus verticalis": .init(back: 0x8E9890, breast: 0xF4DE62, head: 0xA8B0B4, wing: 0x6E645C),
        "Vermivora chrysoptera": .init(back: 0x94A0AA, breast: 0xF7F6F2, head: 0xEFD23A, wing: 0xE8C83A, bib: 0x1E1E20, size: 0.78),
        "Vireo bellii": .init(back: 0x8E9468, breast: 0xF1EDC4, head: 0x8E928A, wing: 0x767C58, size: 0.8),
        "Vireo flavifrons": .init(back: 0x8F9A4C, breast: 0xF4DC4C, head: 0xA2A843, wing: 0x6C7680, size: 0.86),
        "Vireo gilvus": .init(back: 0x97988A, breast: 0xF0EDDF, head: 0x97988A, wing: 0x7D7E72, size: 0.84),
        "Vireo olivaceus": .init(back: 0x8C9460, breast: 0xF5F3EA, head: 0x7B8794, wing: 0x70784C, cheek: 0xF3F0E4, size: 0.86),
        "Vireo philadelphicus": .init(back: 0x84906A, breast: 0xF1E59A, head: 0x84909A, wing: 0x6E7A58, size: 0.82),
        "Vireo solitarius": .init(back: 0x7E8E5C, breast: 0xF8F6EE, head: 0x6E7E90, wing: 0x5E6A54, size: 0.88),
        "Xanthocephalus xanthocephalus": .init(back: 0x222022, breast: 0x262426, head: 0xF2C22E, wing: 0x2A2829),
        "Zenaida macroura": .init(back: 0xB59C86, breast: 0xDDC3AF, head: 0xC4A78F, wing: 0x94806E, size: 1.05),
        "Zonotrichia albicollis": .init(back: 0x96694A, breast: 0xC9C6C1, head: 0x2A2622, wing: 0x7B523A, cheek: 0xF6F3EC, bib: 0xF8F6F0),
        "Zonotrichia leucophrys": .init(back: 0x94785F, breast: 0xC6C5C3, head: 0x24211F, wing: 0x7A5F49, beak: 0xE89A5C, cheek: 0xF6F3EC),
        "Zonotrichia querula": .init(back: 0x97765A, breast: 0xF5F1E8, head: 0x26211F, wing: 0x7B5E46, beak: 0xE8A090, bib: 0x26211F),
    ]
}

/// One bird, standing with its feet at `feet` of a 140-unit-wide box.
struct BirdArt: View {
    let shape: BirdShape
    /// nil: the pale outline of a bird not heard yet.
    var plumage: Plumage?
    var pale = Color(hex: 0xFFF3E0)
    var width: CGFloat = 60

    /// The box in drawing units, and where the feet stand in it.
    static let box = CGSize(width: 140, height: 150)
    static let feet: CGFloat = 108
    var body: some View {
        let shape = shape, plumage = plumage, pale = pale
        Canvas { ctx, size in
            let s = size.width / Self.box.width
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 10, y: 12)
            if let plumage { Self.draw(shape, plumage, in: &ctx) } else {
                Self.outline(shape, in: &ctx)
            }
        }
        .foregroundStyle(pale)
        .frame(width: width, height: width * Self.box.height / Self.box.width)
        .accessibilityHidden(true)
    }

    private static func outline(_ shape: BirdShape, in ctx: inout GraphicsContext) {
        for p in SVG.legs[shape]! { ctx.stroke(p, with: .foreground, style: .init(lineWidth: 3, lineCap: .round)) }
        for p in SVG.silhouette[shape]! { ctx.fill(p, with: .foreground) }
    }

    private static func draw(_ shape: BirdShape, _ c: Plumage, in ctx: inout GraphicsContext) {
        func fill(_ d: String, _ hex: UInt32) { ctx.fill(SVG.path(d), with: .color(Color(hex: hex))) }
        func eye(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, ring: UInt32? = nil) {
            func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ hex: UInt32) {
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: hex)))
            }
            if let ring { dot(x, y, r * 1.5, ring) }
            dot(x, y, r, 0x0C0C0C)
            dot(x + r * 0.33, y - r * 0.33, r * 0.33, 0xFFFFFF)
        }
        for p in SVG.legs[shape]! { ctx.stroke(p, with: .color(Color(hex: 0x3A2A22)), style: .init(lineWidth: 3, lineCap: .round)) }
        switch shape {
        case .songbird, .woodpecker, .shorebird:
            fill(SVG.tail, c.wing)
            fill(SVG.body, c.back)
            fill(SVG.breast, c.breast)
            if c.crest { fill(SVG.crest, c.head) }
            fill(SVG.head, c.head)
            if let cheek = c.cheek { fill(SVG.cheek, cheek) }
            if let bib = c.bib { fill(SVG.bib, bib) }
            if let mask = c.mask { fill(SVG.mask, mask) }
            fill(SVG.wing, c.wing)
            ctx.stroke(SVG.path("M36 64 C46 58 56 56 66 56"), with: .color(.white.opacity(0.28)), style: .init(lineWidth: 2.5, lineCap: .round))
            fill(shape == .woodpecker ? SVG.longBeak : SVG.beak, c.beak)
            // A light ring on a dark head, or the eye would be lost.
            eye(95, 25, 3.6, ring: SVG.luma(c.mask ?? c.head) < 0.25 ? 0x8C857C : nil)
        case .raptor:
            fill(SVG.raptorTail, c.wing)
            fill(SVG.raptorBody, c.breast)
            fill(SVG.raptorWing, c.wing)
            fill(SVG.raptorHead, c.head)
            fill(SVG.raptorBeak, c.beak)
            eye(80, 20, 4.2, ring: 0xE7C04A)
        case .owl:
            fill(SVG.owlBody, c.back)
            fill(SVG.owlBreast, c.breast)
            for x in [46.0, 56, 66, 76] {
                ctx.stroke(SVG.path("M\(x) 72 L\(x) 90"), with: .color(Color(hex: c.wing)), style: .init(lineWidth: 4, lineCap: .round))
            }
            for x in [43.0, 77] {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 19, y: 15, width: 38, height: 38)), with: .color(Color(hex: c.head)))
                eye(x, 34, 7.5, ring: SVG.luma(c.head) < 0.5 ? 0xE7C04A : nil)
            }
            fill("M60 38 L66 45 L60 55 L54 45 Z", 0xF2C230)
        case .goose, .duck, .wader:
            fill(SVG.swimTail, c.wing)
            fill(SVG.swimBody, c.back)
            fill(SVG.swimBreast, c.breast)
            fill(shape == .duck ? SVG.duckHead : shape == .goose ? SVG.gooseHead : SVG.waderHead, c.head)
            if shape == .goose, let cheek = c.cheek { fill("M86 14 C88 23 95 27 99 21 C97 13 91 8 86 14 Z", cheek) }
            fill(SVG.swimWing, c.wing)
            fill(shape == .duck ? "M101 31 L119 37 L102 41 Z" : shape == .goose ? "M103 10 L118 16 L103 20 Z" : "M94 8 L124 15 L94 18 Z", c.beak)
            eye(shape == .duck ? 92 : shape == .goose ? 98 : 90, shape == .duck ? 31 : shape == .goose ? 11 : 11, 3,
                ring: SVG.luma(c.head) < 0.4 ? 0x8C857C : nil)
        }
    }
}

/// The outlines as SVG path data (M, L, C and Z, absolute), as drawn for the mockup.
nonisolated enum SVG {
    static let tail = "M30 60 L0 82 L6 88 L42 74 Z"
    static let body = "M20 66 C34 42 54 34 70 30 C74 12 102 8 106 28 C108 40 104 62 88 74 C70 86 40 82 20 66 Z"
    static let breast = "M104 38 C106 56 92 76 72 80 C60 82 48 80 40 77 C62 74 76 60 82 42 Z"
    static let crest = "M74 22 C76 10 72 4 64 -4 C82 -2 96 4 102 16 Z"
    static let head = "M70 32 C72 12 102 8 106 28 C106 34 105 38 104 40 C94 34 82 32 70 34 Z"
    static let cheek = "M78 32 C88 26 98 28 104 34 C102 42 92 46 82 42 Z"
    static let bib = "M96 40 L106 34 C107 44 103 52 96 54 C92 50 92 44 96 40 Z"
    static let mask = "M97 22 L108 26 L106 40 L97 40 Z"
    static let wing = "M26 64 C38 44 62 42 74 50 C68 68 46 74 26 64 Z"
    static let beak = "M105 25 L120 31 L105 36 Z"
    static let longBeak = "M104 25 L128 31 L104 36 Z"
    static let raptorTail = "M42 92 L36 130 L56 130 L64 96 Z"
    static let raptorBody = "M34 40 C30 14 52 2 70 4 C92 6 98 24 92 40 C102 60 92 86 72 97 C48 102 32 80 34 40 Z"
    static let raptorWing = "M34 34 C52 36 64 50 62 72 C60 88 50 98 42 102 C28 88 26 58 34 34 Z"
    static let raptorHead = "M36 36 C34 14 52 2 70 4 C92 6 98 24 92 38 C78 46 52 46 36 36 Z"
    static let raptorBeak = "M91 17 C104 17 107 27 101 37 C98 30 94 28 88 29 Z"
    static let owlBody = "M24 46 C18 14 40 4 60 6 C80 4 102 14 96 46 C102 74 88 100 60 100 C32 100 18 74 24 46 Z"
    static let owlBreast = "M36 56 C46 66 74 66 84 56 C88 76 80 94 60 96 C40 94 32 76 36 56 Z"
    static let swimTail = "M18 62 L0 50 L24 48 Z"
    static let swimBody = "M12 58 C20 42 46 36 70 41 C86 44 94 52 91 64 C84 82 38 84 12 58 Z"
    static let swimBreast = "M91 54 C94 74 68 80 46 77 C64 74 78 64 80 47 Z"
    static let swimWing = "M22 57 C36 43 60 44 74 54 C64 70 40 72 22 57 Z"
    static let gooseHead = "M74 50 C82 36 82 24 83 13 C85 2 101 1 104 12 C106 20 100 25 96 27 C94 40 98 52 90 62 Z"
    static let duckHead = "M72 50 C74 34 78 23 89 21 C101 20 107 30 103 38 C100 44 95 47 93 55 Z"
    static let waderHead = "M70 50 C80 40 72 24 78 12 C82 1 96 2 97 12 C94 19 87 18 85 25 C82 36 90 46 88 58 Z"

    /// Every part of a shape, for the pale outline.
    static let silhouette: [BirdShape: [Path]] = {
        func parts(_ d: [String]) -> [Path] { d.map(path) }
        let small = [tail, body, beak], swim = [swimTail, swimBody]
        return [.songbird: parts(small), .shorebird: parts(small), .woodpecker: parts([tail, body, longBeak]),
                .raptor: parts([raptorTail, raptorBody, raptorWing, raptorBeak]), .owl: parts([owlBody]),
                .goose: parts(swim + [gooseHead, "M103 10 L118 16 L103 20 Z"]), .duck: parts(swim + [duckHead, "M101 31 L119 37 L102 41 Z"]),
                .wader: parts(swim + [waderHead, "M94 8 L124 15 L94 18 Z"])]
    }()

    static let legs: [BirdShape: [Path]] = {
        let short = [path("M58 78 L55 96 M68 78 L67 96")]
        return [.songbird: short, .woodpecker: short, .shorebird: short, .goose: short, .duck: short,
                .raptor: [path("M62 94 L60 98 M72 94 L72 98")], .owl: [path("M54 97 L54 100 M66 97 L66 100")],
                .wader: [path("M50 70 L48 96 M64 72 L66 96")]]
    }()

    static func path(_ d: String) -> Path {
        var out = Path()
        var numbers: [CGFloat] = [], command: Character = "M"
        func flush() {
            let p = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            switch command {
            case "M": if let a = p.first { out.move(to: a) }
            case "L": p.forEach { out.addLine(to: $0) }
            case "C": for i in stride(from: 0, to: p.count - 2, by: 3) { out.addCurve(to: p[i + 2], control1: p[i], control2: p[i + 1]) }
            default: break
            }
            numbers = []
        }
        var token = ""
        func number() { if let v = Double(token) { numbers.append(v) }; token = "" }
        for ch in d {
            if ch.isLetter {
                number(); flush()
                command = ch
                if ch == "Z" { out.closeSubpath() }
            } else if ch == " " { number() } else { token.append(ch) }
        }
        number(); flush()
        return out
    }

    static func luma(_ hex: UInt32) -> Double {
        (0.299 * Double(hex >> 16 & 0xFF) + 0.587 * Double(hex >> 8 & 0xFF) + 0.114 * Double(hex & 0xFF)) / 255
    }
}
