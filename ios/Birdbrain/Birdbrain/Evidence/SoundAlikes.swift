import Foundation

/// Birds that are easily taken for each other by ear (DECISIONS.md #220): those that copy others, and those that simply
/// sound alike, with what tells them apart. North American birds, under V3.0's scientific names (`EvidenceTests` checks
/// that every name is one BirdNET knows).
nonisolated enum SoundAlikes {
    struct Mimic: Equatable, Sendable {
        let scientific: String
        /// "Blue Jays".
        let plural: String
        let copies: Set<String>
    }

    struct Pair: Equatable, Sendable {
        let birds: Set<String>
        let tip: String
    }

    /// From published sources (Audubon, BirdNote, Cornell Lab and others, Dec 29, 2026; DECISIONS.md #220).
    static let mimics: [Mimic] = [
        .init(scientific: "Cyanocitta cristata", plural: "Blue Jays", copies: [ // Blue Jay
            "Buteo lineatus", // Red-shouldered Hawk
            "Buteo jamaicensis", // Red-tailed Hawk
            "Astur cooperii", // Cooper's Hawk
            "Buteo platypterus", // Broad-winged Hawk
            "Falco sparverius", // American Kestrel
            "Pandion haliaetus", // Osprey
        ]),
        .init(scientific: "Cyanocitta stelleri", plural: "Steller’s Jays", copies: [ // Steller's Jay
            "Buteo jamaicensis", // Red-tailed Hawk
        ]),
        .init(scientific: "Sturnus vulgaris", plural: "Starlings", copies: [ // European Starling
            "Charadrius vociferus", // Killdeer
            "Colinus virginianus", // Northern Bobwhite
            "Sturnella magna", // Eastern Meadowlark
            "Buteo jamaicensis", // Red-tailed Hawk
            "Turdus migratorius", // American Robin
            "Colaptes auratus", // Northern Flicker
            "Contopus virens", // Eastern Wood-Pewee
        ]),
        .init(scientific: "Mimus polyglottos", plural: "Mockingbirds", copies: [ // Northern Mockingbird
            "Thryothorus ludovicianus", // Carolina Wren
            "Cardinalis cardinalis", // Northern Cardinal
            "Cyanocitta cristata", // Blue Jay
            "Baeolophus bicolor", // Tufted Titmouse
            "Turdus migratorius", // American Robin
            "Sialia sialis", // Eastern Bluebird
            "Passer domesticus", // House Sparrow
            "Colaptes auratus", // Northern Flicker
            "Charadrius vociferus", // Killdeer
        ]),
        .init(scientific: "Toxostoma rufum", plural: "Brown Thrashers", copies: [ // Brown Thrasher
            "Colaptes auratus", // Northern Flicker
            "Hylocichla mustelina", // Wood Thrush
            "Antrostomus carolinensis", // Chuck-will's-widow
            "Baeolophus bicolor", // Tufted Titmouse
            "Cardinalis cardinalis", // Northern Cardinal
        ]),
    ]

    private static func pair(_ a: String, _ b: String, _ tip: String) -> Pair { .init(birds: [a, b], tip: tip) }

    static let pairs: [Pair] = [
        pair("Haemorhous mexicanus", "Haemorhous purpureus",
             "A House Finch’s song has a sharp, buzzy note in it. A Purple Finch’s is faster and smooth all through."),
        pair("Dryobates pubescens", "Leuconotopicus villosus",
             "A Downy’s whinny drops in pitch at the end and its “pik” is soft. A Hairy’s rattle stays on one pitch and its “peek” is sharper."),
        pair("Poecile atricapillus", "Poecile carolinensis",
             "A Black-capped usually whistles two clear notes, the second lower. A Carolina usually whistles four, and its “chick-a-dee” is faster and higher."),
        pair("Spizella passerina", "Junco hyemalis",
             "Both trill on one pitch. The sparrow’s is usually dry, like a sewing machine; the junco’s rings more. Even experts mix them up."),
        pair("Spizella passerina", "Setophaga pinus",
             "Both trill on one pitch. The sparrow’s is usually dry; the warbler’s is softer and sweeter."),
        pair("Junco hyemalis", "Setophaga pinus",
             "Both trill on one pitch. The junco’s usually rings; the warbler’s is softer and sweeter."),
        pair("Corvus brachyrhynchos", "Corvus ossifragus",
             "A Fish Crow says a nasal, two-note “ah-ah”. Young American Crows can sound nasal too."),
        pair("Empidonax alnorum", "Empidonax traillii",
             "A Willow says “FITZ-bew”. An Alder says “fee-BEE-o”."),
        pair("Sturnella magna", "Sturnella neglecta",
             "An Eastern sings simple, plaintive whistles. A Western sings a rich, flute-like jumble."),
        pair("Turdus migratorius", "Pheucticus ludovicianus",
             "The grosbeak sings like a robin, but purer and without breaks, and its call squeaks like a sneaker."),
        pair("Turdus migratorius", "Piranga olivacea",
             "The tanager sounds like a robin with a sore throat."),
        pair("Pheucticus ludovicianus", "Piranga olivacea",
             "The grosbeak is pure and sweet. The tanager is hoarse, like a robin with a sore throat."),
        pair("Vireo olivaceus", "Vireo solitarius",
             "The Blue-headed sings more slowly."),
        pair("Zenaida macroura", "Bubo virginianus",
             "The dove coos, and its second note is higher. The owl’s hoots are deep and stay on about one pitch."),
        pair("Astur cooperii", "Accipiter striatus",
             "A Sharp-shinned is higher, “kik-kik-kik”. The two can overlap."),
        pair("Branta canadensis", "Branta hutchinsii",
             "A Cackling Goose is higher."),
        pair("Catharus ustulatus", "Catharus guttatus",
             "A Swainson’s song spirals upward. A Hermit starts on one long, clear note."),
        pair("Catharus guttatus", "Hylocichla mustelina",
             "A Hermit starts on one long, clear note. A Wood Thrush sings “ee-oh-lay”."),
        pair("Catharus ustulatus", "Hylocichla mustelina",
             "A Swainson’s song spirals upward. A Wood Thrush sings “ee-oh-lay”."),
        pair("Dryocopus pileatus", "Colaptes auratus",
             "A flicker’s long rattle keeps a steady pace. A Pileated’s is more resonant and less even."),
        pair("Melanerpes carolinus", "Melanerpes erythrocephalus",
             "A Red-bellied rolls its “churr”. A Red-headed is higher and hoarse."),
        pair("Spinus tristis", "Spinus pinus",
             "A siskin adds a harsh, rising “zreeee”."),
        pair("Troglodytes aedon", "Nannus hiemalis",
             "A House Wren’s song is short and bubbling. A Winter Wren’s is very long, high and tinkling."),
        pair("Certhia americana", "Regulus satrapa",
             "A kinglet gives quick, thin notes, often in threes. A creeper gives a longer, soft “seee”."),
        pair("Regulus satrapa", "Bombycilla cedrorum",
             "A kinglet gives quick, thin notes, often in threes. A waxwing gives a very high whistle or a buzzy “sree”."),
        pair("Certhia americana", "Bombycilla cedrorum",
             "A creeper gives a soft “seee”. A waxwing gives a very high whistle or a buzzy “sree”."),
    ]

    static func mimics(of scientific: String) -> [Mimic] { mimics.filter { $0.copies.contains(scientific) } }

    /// The birds it is mixed up with, each with the tip.
    static func alike(_ scientific: String) -> [(scientific: String, tip: String)] {
        pairs.filter { $0.birds.contains(scientific) }.compactMap { p in
            p.birds.first { $0 != scientific }.map { ($0, p.tip) }
        }
    }
}
