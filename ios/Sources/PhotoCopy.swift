import Foundation

/// User-facing text of photo sync (es-ES). The iPhone says «este iPhone» where Android says
/// «este móvil».
enum PhotoCopy {
    // Estado card «Fotos para su móvil»
    static let cardTitle = "Fotos para su móvil"
    static let cardBody = "Salen en su álbum FOTOS y, mientras se carga el móvil, como marco de fotos."
    static func counter(_ n: Int) -> String {
        n == 0 ? "Todavía no le has mandado fotos." : "\(n) de \(PhotoRules.capAlbumRows) fotos en su álbum"
    }
    static func sending(_ n: Int) -> String { n == 1 ? "Enviando 1 foto…" : "Enviando \(n) fotos…" }
    static func waiting(_ n: Int) -> String {
        n == 1 ? "1 foto esperando conexión. Se enviará sola." : "\(n) fotos esperando conexión. Se enviarán solas."
    }
    static let send = "Mandar fotos"
    static let seeAndRemove = "Ver y quitar"
    static func backfill(_ n: Int) -> String {
        n == 1 ? "Tienes 1 foto de una cara o de una caja guardada solo en este iPhone."
            : "Tienes \(n) fotos de caras o cajas guardadas solo en este iPhone."
    }
    static func backfillButton(_ n: Int) -> String { n == 1 ? "Mandarla a su móvil" : "Mandarlas a su móvil" }
    static let albumFull = "Su álbum ya tiene \(PhotoRules.capAlbumRows) fotos. Quita alguna para mandar más."
    static let notReady = "La nube todavía no está preparada para fotos."
    static let noCloud = "Conecta la nube para mandarle fotos."
    static let hint = "Las verá de la más nueva a la más antigua. Sin wifi, cada foto gasta en su móvil como medio mega de datos."
    static let privacy = "Las fotos viajan sin la ubicación ni los datos de la cámara y se guardan en vuestra nube familiar. Manda solo fotos de personas que estén de acuerdo."

    // Signature
    static let signatureField = "Tu nombre en las fotos"
    static let signaturePlaceholder = "Por ejemplo, Pilar"
    static func signatureHelp(_ name: String) -> String {
        name.isEmpty
            ? "Si lo dejas vacío pondrá «Te la mandó tu familia»."
            : "Máximo \(PhotoRules.senderMax) letras. En su móvil pondrá «Te la mandó \(name)»."
    }
    static let askNameTitle = "¿Con qué nombre las mandas?"
    static let askNameGo = "Seguir"
    static let askNameNone = "Sin nombre"

    // Sheet «Su álbum de fotos»
    static let sheetTitle = "Su álbum de fotos"
    static let tilePreparing = "Preparando…"
    static let tileSending = "Enviando…"
    static let tileWaiting = "Esperando conexión"
    static let tileSent = "Enviada"
    static let tileFailed = "No se pudo enviar. Toca para reintentar."
    static let removeTitle = "¿Quitar esta foto de su móvil?"
    static let removeMessage = "Desaparecerá de su álbum la próxima vez que su móvil se conecte."
    static let remove = "Quitar"
    static let cancel = "Cancelar"
    static let toastSent = "Fotos enviadas a su móvil."
    static let toastRemoved = "Foto quitada."
    static let toastRemoveOffline = "Sin conexión. Se quitará sola cuando vuelva."
    static let refusedBlank = "Esta foto está casi negra. Su móvil no la enseñaría."
    static let refusedUnreadable = "No se pudo abrir esa foto."
    static let refusedTooBig = "La foto es demasiado grande."

    static func refusal(_ failure: PhotoEncoder.Failure) -> String {
        switch failure {
        case .blank: return refusedBlank
        case .unreadable: return refusedUnreadable
        case .tooBig: return refusedTooBig
        }
    }

    // Contact and medicine editors
    static let removePhoto = "Quitar foto"
    static let sendIt = "Mandarla a su móvil"
    static let retry = "Reintentar"

    static func removeFaceTitle(_ name: String) -> String { "¿Quitar la foto de \(name)?" }
    static func removeFaceMessage(hasDrawing: Bool) -> String {
        hasDrawing ? "En su móvil volverá a salir su dibujo." : "En su móvil volverán a salir sus iniciales."
    }
    static let removeBoxTitle = "¿Quitar la foto de la caja?"
    static let removeBoxMessage = "Su móvil dejará de enseñarla."
    static let boxFooter = "La foto de la caja se envía a su móvil y sale cuando toca tomarla. Tu voz se queda en este iPhone: todavía no se envía, allí oirá la voz del móvil."

    /// The status line under a face (`box` false) or a medicine box photo (`box` true).
    static func note(_ note: PhotoNote, box: Bool) -> String? {
        let photo = box ? "la foto de la caja" : "la foto"
        let startPhoto = box ? "La foto de la caja" : "La foto"
        switch note {
        case .none:
            return nil
        case .pickedNotSaved:
            return box
                ? "Al guardar, la foto de la caja se enviará a su móvil."
                : "Al guardar, la foto se enviará a su móvil y saldrá en su botón de llamada y en la agenda."
        case .sending:
            return "Enviando \(photo) a su móvil…"
        case .offline:
            return "Sin conexión. \(startPhoto) se enviará sola cuando vuelva."
        case .done(let notSeen):
            let sent = box ? "Foto de la caja enviada a su móvil." : "Foto enviada a su móvil."
            return notSeen ? sent + " La verá cuando su móvil se conecte." : sent
        case .localOnly:
            return box ? "Esta foto de la caja solo está en este iPhone." : "Esta foto solo está en este iPhone."
        case .noCloud:
            return "\(startPhoto) se queda en este iPhone. Cuando conectes la nube podrás mandarla a su móvil."
        case .failed(let reason):
            return "No se pudo enviar \(photo): \(reason)."
        }
    }
}
