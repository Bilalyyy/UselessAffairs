extension GalleryClosure {
    var notice: String {
        switch self {
        case .funds:
            "No debate this sitting. The Treasury has authorised the House to remain silent."
        case .time:
            "No debate this sitting. The time allotted for disagreement has expired."
        case .interrupted:
            "The debate was discontinued. The Clerk has declined to minute half an argument."
        }
    }
}
