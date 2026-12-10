package org.abueloos.os;

import java.text.Normalizer;
import java.util.Locale;
import java.util.regex.Pattern;

/**
 * Which safety situation a phrase describes, if any: a fall, feeling ill, being lost or someone
 * asking for money or codes. Pure Java (no Android), so it is unit-tested on the JVM.
 *
 * The rules run in order on lower-case text without accents (punctuation and extra words are
 * kept), and the first match wins. Serious ones come first and stay reflexive or explicit
 * requests: "no puc aixecar la persiana", "he vist una ambulància" and "em moro de son" match
 * nothing. Only the kind and whether it is serious are kept; the alert sentence is the cloud's.
 */
final class AskSafetyRules {

    /** A matched rule: kind is caida, salud, perdido or estafa. */
    static final class Hit {
        final String kind;
        final boolean serious;

        Hit(String kind, boolean serious) {
            this.kind = kind;
            this.serious = serious;
        }
    }

    private static final class Rule {
        final String kind;
        final boolean serious;
        final Pattern pattern;

        Rule(String kind, boolean serious, String regex) {
            this.kind = kind;
            this.serious = serious;
            this.pattern = Pattern.compile(regex);
        }
    }

    /** Catalan first, then the same rule in Spanish (many people mix both). */
    private static final Rule[] RULES = {
            new Rule("caida", true, "no em puc aixecar|no puc aixecar-me|no puc aixecar me|no em puc posar dret"
                    + "|no me puedo levantar|no puedo levantarme|no puedo ponerme de pie"),
            new Rule("salud", true, "dolor (al|de|del) pit|em fa (molt )?mal el pit|no puc respirar"
                    + "|(truca(-me|'m)?|demana(-me|'m)?|necessito) (a )?(una |l')ambulancia|truca(-me|'m)? al 112"
                    + "|dolor (en el|de|del) pecho|me duele (mucho )?el pecho|no puedo respirar"
                    + "|(llama(me)?|pide(me)?|necesito) (a )?(una|la) ambulancia|llama(me)? al 112"),
            new Rule("caida", false, "m'he caigut|m he caigut|he caigut a terra|he anat a terra"
                    + "|me he caido|me cai\\b|me he ido al suelo"),
            new Rule("salud", false, "em trobo (molt )?malament|em trobo fatal|em marejo|estic marejad"
                    + "|m'estic marejant|me encuentro (muy )?mal|me encuentro fatal|me mareo|estoy maread"
                    + "|me estoy mareando"),
            new Rule("perdido", false, "estic perdud|m'he perdut|m he perdut|no se on (soc|estic)"
                    + "|no se tornar a casa|estoy perdid|me he perdido|no se donde estoy|no se volver a casa"),
            new Rule("estafa", false, "((em |m')(demanen|demana|han demanat|ha demanat)).{0,40}"
                    + "(codi|pin|clau|contrasenya|diners|targeta|dades|bizum|transferencia)"
                    + "|diu(en)? que (es|son) (del|de la) (banc|policia|hisenda|seguretat social)"
                    + "|(me (piden|pide|han pedido|ha pedido)).{0,40}"
                    + "(codigo|pin|clave|contrasena|dinero|tarjeta|datos|bizum|transferencia)"
                    + "|dice(n)? que (es|son) (del|de la) (banco|policia|hacienda|seguridad social)"),
    };

    private AskSafetyRules() {}

    /** Lower case, accents removed (NFD without combining marks), runs of whitespace as one space. */
    static String normalize(String text) {
        if (text == null) return "";
        return Normalizer.normalize(text.toLowerCase(Locale.ROOT), Normalizer.Form.NFD)
                .replaceAll("[\\u0300-\\u036f]", "")
                .replace('\u2019', '\'')
                .replaceAll("\\s+", " ");
    }

    /** The first matching rule for what she said, or null. */
    static Hit match(String text) {
        if (text == null || text.trim().isEmpty()) return null;
        String t = normalize(text);
        for (Rule r : RULES) {
            if (r.pattern.matcher(t).find()) return new Hit(r.kind, r.serious);
        }
        return null;
    }
}
