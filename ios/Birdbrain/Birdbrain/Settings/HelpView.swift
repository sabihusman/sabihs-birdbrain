import SwiftUI

/// Settings › How it works (DECISIONS.md #189): the web app's Help page (`src/ui/views/help.ts`) with its facts made
/// true for the iPhone: the models are in the app, listening carries on with the screen off, places and towns are
/// named by Apple Maps, and nothing a website could lose applies.
nonisolated enum Help {
    /// The seven steps, the web app's `PIPELINE_STAGES` word for word (the iPhone runs the same steps).
    static let steps: [(title: String, text: String)] = [
        ("Microphone", "The mic captures sound; it stays on your phone."),
        ("Resample", "Converted to mono at 48 kHz (BirdNET+ V3.0 then works at 32 kHz)."),
        ("Window", "Cut into overlapping 3 s windows so no call falls between them."),
        ("Spectrogram", "Each window becomes two pictures of pitch over time (0–3 kHz, 0.5–15 kHz)."),
        ("Neural network", "A neural network scores every class it knows (11,725 in BirdNET+ V3.0); several can score high."),
        ("Location & season", "A second model drops species not expected here this week."),
        ("Result", "Anything above your minimum is shown."),
    ]

    /// "Ollama Cloud, or Google Gemini as backup" (`describeAiServices`).
    static func aiServices(_ list: [String]?) -> String {
        guard let list, !list.isEmpty else { return "an AI service" }
        if list.count == 1 { return list[0] }
        if list.count == 2 { return "\(list[0]), or \(list[1]) as backup" }
        return "\(list[0]), with \(list.dropFirst().joined(separator: " then ")) as backups"
    }

    static let aiServicesKey = "birdbrain.ai-services.v1"
}

struct HelpView: View {
    @AppStorage(Help.aiServicesKey) private var storedServices = ""
    @AppStorage(EbirdSwitch.key) private var ebird = false
    @Environment(\.palette) private var palette

    private var services: [String]? {
        storedServices.isEmpty ? nil : storedServices.split(separator: "\n").map(String.init)
    }

    var body: some View {
        List {
            Group {
                Section("How it works") {
                    para("Your iPhone cuts sound into overlapping 3 s windows and BirdNET (Cornell Lab of Ornithology, Chemnitz University of Technology) identifies each one on the phone with BirdNET+ V3.0. The model is in the app, so identifying works without a connection. A second small model uses your location and the week to hold back unlikely species (“Not usual here”).")
                    para("Sound, recordings and the places of your sightings are never uploaded; they stay on this phone. Recordings are saved as 16-bit WAV at 48 kHz.")
                    para("Map › Places groups sightings into areas about 1 km across (a sighting joins an area within 1 km of its centre, or starts one). Their names, and the town on Listen, come from Apple Maps, which is sent only the rounded point (about 100 m for a place, about 1 km for the town). Names are kept for 180 days.")
                    para("In Sightings › Species, ✓ marks birds you’ve spotted and “Spotted by me” lists them. Members see each bird’s clip on its page. Signed-in members see the same ticks on all their devices: only each bird’s name and last day go to the server for that.")
                }
                Section("How BirdNET decides") {
                    ForEach(Array(Help.steps.enumerated()), id: \.offset) { i, s in
                        Text("\(i + 1). \(Text(s.title).bold()): \(s.text)").foregroundStyle(palette.text)
                    }
                    Text("BirdNET says which species are in each 3 s window. It can’t separate overlapping calls or count birds.")
                        .font(.footnote).foregroundStyle(palette.muted)
                }
                Section("What it cannot do") {
                    point("Overlapping calls.", "It can’t separate overlapping calls, count birds or say which bird made which sound.")
                    point("Accuracy.", "Confidence isn’t the chance of being right. Rare birds, mimics, wind and distance cause mistakes; treat results as suggestions.")
                    point("Battery.", "With the screen off it keeps listening, and the microphone and the model keep running. Stop when you’re done.")
                    point("Keeping your data.", "Deleting the app deletes its recordings and sightings. Export what you want to keep (Settings › Birds and recordings).")
                }
                Section("The free trial") {
                    para("Listening is free for 7 days. After that, one purchase keeps it; there is no subscription, and nothing is charged by itself. Saved birds, recordings, the map and the calendar stay open without it. Apple takes the payment: Birdbrain learns only whether it was bought. An account does not replace the purchase.")
                    para("On another iPhone with the same Apple Account, tap Restore purchase (Settings › Trial and purchase). A code from Sabih is entered there too.")
                }
                Section("Friends (members)") {
                    para("In Settings › Account you set your name and password. Under Friends and sharing you invite friends by email, answer invites and choose who sees your list. Members accept there; others get an email, and the invite waits there once they join with that address. 10 invites a day, valid 30 days.")
                    para("With an account, your bird list (each bird’s name and the day you last spotted it) is kept on the server, so your devices match: no times, places, recordings or counts. Friends see it only if you turn sharing on, as “Spotted by …” on Species and on each species page.")
                    para("Turning sharing off hides it from friends at once; deleting your account removes it from the server. Recordings stay on this phone until you delete them (Settings › Birds and recordings).")
                    para("“Block or report”, under a friend or an invite, ends it and stops new invites both ways. They aren’t told. A report also goes to Sabih.")
                }
                Section("Ask about this bird (members)") {
                    para("Members tap Ask on a bird’s picture, or ask on a recording’s page: 3 questions a day, about birds you’ve found. It is for people 18 and over and starts only after you allow it, and Settings › Account can take that back. Your questions and their answers stay on this phone; read or clear them there under Past questions. The server fetches Wikipedia (biology)\(ebird ? ", NatureServe (conservation status) and eBird (sightings, last 30 days)" : " and NatureServe (conservation status)"); the answer comes from \(Help.aiServices(services)), using those only, naming each fact’s source and saying when they differ. Cached: Wikipedia 7 days, NatureServe 30\(ebird ? ", eBird 1 hour" : "").")
                    para("Sent: the species, your question and your state/province (US-IA, US-IL, US-WA, CA-AB, CA-ON, else “none”). \(ebird ? "“Near me” questions add your position rounded to ~10 km. " : "")Nothing else; the note under the box shows exactly what’s sent.")
                }
                Section("How sure is it?") {
                    para("On a bird’s card, its row in Sightings, a recording or Last night, and the picture on its page: how clear the sound was, whether the bird is expected here this week, and any doubt, such as a Blue Jay that copies hawks. The verdict follows simple rules; it is not a measured chance.")
                    if ebird { para("Members can also check eBird. Only on that tap, the bird’s name and your position rounded to ~10 km are sent; back come the number of places that reported it within 50 km in the last 30 days, and the latest day.") }
                }
                Section("Why this ID") {
                    para("On a recording’s page, and on a member’s species clip, Why this ID mutes one part at a time and re-runs the model; the parts that mattered most are outlined in the bird’s colour. Medium detail by default (Settings › Identification).")
                }
                Section("Credits and licences") {
                    Text("BirdNET+ V3.0 model files by Lasseck, Eibl, Klinck and Kahl (Cornell Lab of Ornithology and Chemnitz University of Technology), [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0); bird names follow the BirdNET+ Taxonomy v0.5, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).")
                    Link("BirdNET (Cornell Lab of Ornithology)", destination: URL(string: "https://birdnet.cornell.edu/")!)
                    Text("BirdNET+ V3.0 runs on Microsoft’s ONNX Runtime (MIT).")
                    Text("App code is MIT licensed. Maps and place names from Apple Maps. Species text and images from Wikipedia and Wikimedia Commons, each under its own licence.")
                    Link("Welcome photo: \(Welcome.credit)", destination: Welcome.creditURL)
                    Link("Source code on GitHub", destination: URL(string: "https://github.com/sabihusman/sabihs-birdbrain")!)
                }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle("How it works")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshServices() }
    }

    private func para(_ text: String) -> some View { Text(text).foregroundStyle(palette.text) }

    private func point(_ title: String, _ text: String) -> some View {
        Text("\(Text(title).bold()) \(text)").foregroundStyle(palette.text)
    }

    /// The AI services by company name, from the server's public list (`GET /v1/ai-services`, #90); kept for offline.
    private func refreshServices() async {
        _ = await AskRules.services() // stores them for `storedServices`
    }
}
