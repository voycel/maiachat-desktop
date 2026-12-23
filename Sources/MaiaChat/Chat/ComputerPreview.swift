/// The card under a reply when the agent used its computer: latest screenshot and step count.
struct ComputerPreview: Equatable {
    let computerId: String
    let name: String
    var screenshotId: String?
    var steps: Int
}
