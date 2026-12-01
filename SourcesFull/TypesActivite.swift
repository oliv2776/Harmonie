import Foundation
import AppKit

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


    /// Identifiant d'image utilisé par l'application officielle pour ce type.
    /// Relevé dans son code : la fonction `getDefaultActivityIcon` associe
    /// chaque type à une image précise. C'est ce que la télécommande affiche.
    var icone: String {
        switch self {
        case .regarderTV: return "_3BF99E7B-9904-4AFA-8D3D-7337CD8E9BFD"
        case .regarderDVD: return "_BAB09C4A-E61D-4284-B1F3-84135F562217"
        case .jouer: return "_9D24EB35-468B-4148-A6A2-BB764AA9609C"
        case .ecouterMusique: return "_72D0AAB4-2ED8-4644-84D2-0031BDAE356E"
        case .appelVideo: return "_363CE48C-B589-48FA-99D9-6AE5056C1E9C"
        case .regarderAppleTV: return "_0F40F257-68C8-4F24-9561-3CB3441DA395"
        case .pcTV: return "_468668AB-2587-4662-9E89-CF66BD70F314"
        case .smartTV: return "_D636FD4E-016C-447F-BA4A-25E8943E23F4"
        case .regarderFireTV: return "_5F5E0C9D-1D5A-4F6F-9DD4-243AFCCD8285"
        case .ecouterSonos: return "_4A703D51-717D-4BD3-8457-3442879A7DCC"
        case .regarderApp: return "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
        case .ecouterEnceintes: return "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
        case .regarderRoku: return "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
        case .personnalise: return "_53469038-7E1C-4241-B9BD-BAE95CC0509C"
        }
    }

    /// Icône officielle de Logitech, extraite de son sprite `activity-icons*.png`.
    var image: NSImage? {
        guard let url = Bundle.main.url(forResource: "activite-\(rawValue)",
                                        withExtension: "png", subdirectory: "icones"),
              let image = NSImage(contentsOf: url) else { return nil }
        return image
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
