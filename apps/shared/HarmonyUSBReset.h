#ifndef HARMONY_USB_RESET_H
#define HARMONY_USB_RESET_H

#include <stdint.h>

/// Force la réénumération USB du périphérique (équivalent logiciel d'un
/// débranchement / rebranchement). Sert à débloquer un endpoint interrupt
/// laissé figé par une session interrompue en pleine transaction.
///
/// Retourne 0 en cas de succès, une valeur négative sinon :
///    -1 périphérique introuvable
///    -2 création du plug-in impossible
///    -3 requête d'interface impossible
///   >0  code IOReturn de la réénumération
int harmony_usb_re_enumerate(uint16_t vendor_id, uint16_t product_id);

#endif
