import Foundation

/// Types d'activités pris en charge par la télécommande.
///
/// Relevés dans le code de l'application officielle. Chaque type détermine
/// l'**icône affichée** par la télécommande : il n'y a pas d'image à fournir,
/// tout est dans le firmware.
enum TypesActivite: Int, CaseIterable, Identifiable {
    case regarderTV = 1
    case regarderDVD = 2
    case jouer = 3
    case ecouterMusique = 4
    case personnalise = 5
    case appelVideo = 8
    case regarderAppleTV = 9
    case regarderRoku = 10
    case pcTV = 11
    case smartTV = 12
    case regarderFireTV = 13
    case ecouterSonos = 14
    case regarderApp = 15
    case ecouterEnceintes = 16

    var id: Int { rawValue }

    /// Nom transmis dans le champ `SuggestedDisplay`.
    var code: String {
        switch self {
        case .regarderTV: return "WatchTV"
        case .regarderDVD: return "WatchDvd"
        case .jouer: return "PlayGame"
        case .ecouterMusique: return "ListenToMusic"
        case .personnalise: return "Custom"
        case .appelVideo: return "MakeVideoCall"
        case .regarderAppleTV: return "WatchAppleTV"
        case .regarderRoku: return "WatchRoku"
        case .pcTV: return "PCTV"
        case .smartTV: return "SmartTV"
        case .regarderFireTV: return "WatchFireTV"
        case .ecouterSonos: return "ListenToSonos"
        case .regarderApp: return "WatchApp"
        case .ecouterEnceintes: return "ListenToSpeakers"
        }
    }

    var libelle: String {
        switch self {
        case .regarderTV: return "Regarder la télévision"
        case .regarderDVD: return "Regarder un DVD"
        case .jouer: return "Jouer"
        case .ecouterMusique: return "Écouter de la musique"
        case .personnalise: return "Personnalisée"
        case .appelVideo: return "Appel vidéo"
        case .regarderAppleTV: return "Regarder Apple TV"
        case .regarderRoku: return "Regarder Roku"
        case .pcTV: return "PC à la télévision"
        case .smartTV: return "Smart TV"
        case .regarderFireTV: return "Regarder Fire TV"
        case .ecouterSonos: return "Écouter Sonos"
        case .regarderApp: return "Regarder une application"
        case .ecouterEnceintes: return "Écouter des enceintes"
        }
    }

    var symbole: String {
        switch self {
        case .ecouterMusique, .ecouterSonos, .ecouterEnceintes: return "music.note"
        case .jouer: return "gamecontroller"
        case .regarderDVD: return "opticaldisc"
        case .appelVideo: return "video"
        case .pcTV: return "desktopcomputer"
        case .personnalise: return "star"
        default: return "tv"
        }
    }
}
