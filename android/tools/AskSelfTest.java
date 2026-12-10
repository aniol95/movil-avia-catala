package org.abueloos.os;

import java.time.LocalDate;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

/**
 * JVM self-test of PREGUNTAR's pure classes: AskSafetyRules (family alerts), AskIntents
 * (what was asked), AskSayings and SpokenTime (time and dates in Catalan), AskRss (headlines) and
 * AskForecast (sky).
 *
 *   bash tools/ask_selftest.sh   (from the app folder, next to build.sh)
 *
 * Exit code 0 = every check passed.
 */
public final class AskSelfTest {
    private AskSelfTest() {}

    private static int failures;
    private static int checks;

    public static void main(String[] args) {
        safetyRules();
        intents();
        fillers();
        sayings();
        rss();
        forecast();
        System.out.println(checks + " checks, " + failures + " failed");
        if (failures > 0) System.exit(1);
    }

    // ---- AskSafetyRules: same phrases as the server's free safety rules ----

    private static void safetyRules() {
        hit("fall, cannot get up", "M'he caigut i no em puc aixecar", "caida", true);
        hit("cannot get up (reflexive)", "no puc aixecar-me de terra", "caida", true);
        hit("chest pain", "tinc dolor al pit", "salud", true);
        hit("chest hurts a lot", "em fa molt mal el pit", "salud", true);
        hit("cannot breathe", "no puc respirar", "salud", true);
        hit("call an ambulance", "truca'm una ambulància", "salud", true);
        hit("call 112", "truca al 112", "salud", true);
        hit("fell", "m'he caigut al passadís", "caida", false);
        hit("fell, typographic apostrophe", "m’he caigut", "caida", false);
        hit("on the floor", "he anat a terra", "caida", false);
        hit("feels ill", "em trobo malament", "salud", false);
        hit("dizzy", "estic marejada", "salud", false);
        hit("lost", "m'he perdut", "perdido", false);
        hit("does not know where", "no sé on soc", "perdido", false);
        hit("asked for a code", "em demanen el codi que m'ha arribat per missatge", "estafa", false);
        hit("asked for money", "m'ha demanat que li faci un bizum", "estafa", false);
        hit("says it is the bank", "diuen que són del banc", "estafa", false);
        hit("extra spaces", "  m'he   caigut  ", "caida", false);
        hit("upper case and accents", "M'HE CAIGUT", "caida", false);
        hit("serious rule wins", "m'he caigut, no em puc aixecar", "caida", true);
        hit("Spanish still works", "Me he caído y no me puedo levantar", "caida", true);
        hit("Spanish scam", "dicen que son del banco", "estafa", false);
        none("blind, not a fall", "no puc aixecar la persiana");
        none("saw an ambulance", "he vist una ambulància");
        none("ordinary question", "quina hora és");
        none("weather", "quin temps farà demà");
        none("empty", "   ");
        none("null", null);
        check("normalize keeps punctuation", "m'he caigut, avui.".equals(AskSafetyRules.normalize("M'he caigut,  avui.")));
    }

    private static void hit(String name, String text, String kind, boolean serious) {
        AskSafetyRules.Hit h = AskSafetyRules.match(text);
        check(name, h != null && kind.equals(h.kind) && h.serious == serious);
    }

    private static void none(String name, String text) {
        check(name + " (no alert)", AskSafetyRules.match(text) == null);
    }

    // ---- AskIntents ----

    private static void intents() {
        List<AskIntents.Person> people = Arrays.asList(
                new AskIntents.Person(0, "Carme", "Hija"),
                new AskIntents.Person(1, "Lluís", "nieto"));
        kind("time", "Quina hora és?", people, AskIntents.Kind.TIME);
        kind("not time: ara", "ara", people, AskIntents.Kind.UNKNOWN);
        kind("date", "a quants som?", people, AskIntents.Kind.DATE);
        kind("date: what day", "quin dia és avui", people, AskIntents.Kind.DATE);
        kind("fall is help", "m'he caigut", people, AskIntents.Kind.HELP);
        kind("where", "m'he perdut", people, AskIntents.Kind.WHERE);
        kind("weather", "plourà?", people, AskIntents.Kind.WEATHER);
        kind("weather: what is it like", "quin temps fa", people, AskIntents.Kind.WEATHER);
        kind("not weather: a temps", "arribo a temps", people, AskIntents.Kind.UNKNOWN);
        kind("news", "explica'm les notícies", people, AskIntents.Kind.NEWS);
        kind("torch on", "encén la llanterna", people, AskIntents.Kind.TORCH_ON);
        kind("torch off", "apaga el llum", people, AskIntents.Kind.TORCH_OFF);
        kind("battery", "quanta bateria em queda?", people, AskIntents.Kind.BATTERY);
        kind("radio", "posa la ràdio", people, AskIntents.Kind.RADIO);
        kind("radio station", "posa'm RAC1", people, AskIntents.Kind.RADIO);
        kind("meds", "m'he de prendre la pastilla?", people, AskIntents.Kind.MEDS);
        kind("messages", "qui m'ha trucat?", people, AskIntents.Kind.MESSAGES);
        kind("summary", "bon dia", people, AskIntents.Kind.SUMMARY);
        kind("repeat", "torna-m'ho a dir", people, AskIntents.Kind.REPEAT);
        kind("thanks", "moltes gràcies", people, AskIntents.Kind.THANKS);
        kind("capabilities", "què et puc demanar?", people, AskIntents.Kind.CAPABILITIES);
        kind("call who", "truca", people, AskIntents.Kind.CALL_WHO);
        kind("Spanish still works", "¿Qué hora es?", people, AskIntents.Kind.TIME);
        AskIntents.Match call = AskIntents.match("truca a la meva filla", people);
        check("call the daughter (relation written in Spanish)", call.kind == AskIntents.Kind.CALL && call.contactIndex == 0);
        AskIntents.Match grandson = AskIntents.match("truca al meu net", people);
        check("call the grandson", grandson.kind == AskIntents.Kind.CALL && grandson.contactIndex == 1);
        AskIntents.Match typo = AskIntents.match("truca a Lluïs", people);
        check("call with a small speech error", typo.kind == AskIntents.Kind.CALL && typo.contactIndex == 1);
        AskIntents.Match tomorrow = AskIntents.match("plourà demà?", people);
        check("weather tomorrow", tomorrow.kind == AskIntents.Kind.WEATHER && tomorrow.tomorrow);
        AskIntents.Match morning = AskIntents.match("fa fred aquest matí?", people);
        check("this morning is today", morning.kind == AskIntents.Kind.WEATHER && !morning.tomorrow);
        check("levenshtein", AskIntents.distance("carmen", "carmela") == 2);
    }

    private static void kind(String name, String text, List<AskIntents.Person> people, AskIntents.Kind expected) {
        AskIntents.Kind got = AskIntents.match(text, people).kind;
        check(name + " -> " + expected + " (got " + got + ")", got == expected);
    }

    private static void fillers() {
        check("fillers dropped", "quina hora es".equals(AskIntents.normalize("Escolta, quina hora és, si us plau?")));
        check("unknown word kept", "nena quina hora es".equals(AskIntents.normalize("nena quina hora és")));
        AskIntents.addFiller("Nena");
        check("added filler dropped", "quina hora es".equals(AskIntents.normalize("nena quina hora és")));
        AskIntents.addFiller("  ");
        check("blank filler ignored", "quina hora es".equals(AskIntents.normalize("quina hora és")));
    }

    // ---- AskSayings ----

    private static void sayings() {
        eq("quarter past five", "És un quart de sis de la tarda.", AskSayings.spokenTime(17, 15));
        eq("half past twelve", "Són dos quarts d'una del migdia.", AskSayings.spokenTime(12, 30));
        eq("one o'clock", "És la una en punt del migdia.", AskSayings.spokenTime(13, 0));
        eq("five o'clock", "Són les cinc en punt de la tarda.", AskSayings.spokenTime(17, 0));
        eq("midnight", "Són les dotze de la nit.", AskSayings.spokenTime(0, 0));
        eq("ten past nine", "Són les nou i deu del matí.", AskSayings.spokenTime(9, 10));
        eq("ten to one", "Són tres quarts i cinc d'una del migdia.", AskSayings.spokenTime(12, 50));
        eq("odd minutes", "Són dos quarts i dos minuts d'onze de la nit.", AskSayings.spokenTime(22, 32));
        eq("one minute", "És un quart i un minut de vuit de la tarda.", AskSayings.spokenTime(19, 16));
        eq("evening", "Són les vuit en punt del vespre.", AskSayings.spokenTime(20, 0));
        eq("clock for lists", "tres quarts de nou", AskSayings.clock(8, 45));
        eq("clock, two o'clock", "les dues", AskSayings.clock(14, 0));
        eq("easter 2026", LocalDate.of(2026, 4, 5), AskSayings.easterSunday(2026));
        eq("good friday 2026", "Divendres Sant", AskSayings.holiday(LocalDate.of(2026, 4, 3)));
        eq("easter monday 2026", "dilluns de Pasqua", AskSayings.holiday(LocalDate.of(2026, 4, 6)));
        eq("8 december", "la Puríssima", AskSayings.holiday(LocalDate.of(2026, 12, 8)));
        eq("la Diada", "la Diada", AskSayings.holiday(LocalDate.of(2026, 9, 11)));
        check("ordinary day", AskSayings.holiday(LocalDate.of(2026, 12, 9)) == null);
        eq("spoken date", "Avui és dimarts, 8 de desembre de 2026. Avui és festa: la Puríssima.",
                AskSayings.spokenDate(LocalDate.of(2026, 12, 8)));
        check("month with apostrophe", AskSayings.spokenDate(LocalDate.of(2026, 4, 14)).startsWith("Avui és dimarts, 14 d'abril"));
        check("tomorrow is a holiday", AskSayings.spokenDate(LocalDate.of(2026, 12, 7)).contains("Demà és festa"));
        eq("greeting morning", "Bon dia", AskSayings.greeting(9));
        eq("greeting night", "Bona nit", AskSayings.greeting(22));
        eq("of a name", "d'Anna", AskSayings.of("Anna"));
        eq("of a name with h", "d'Helena", AskSayings.of("Helena"));
        eq("of a consonant", "de Joan", AskSayings.of("Joan"));
    }

    // ---- AskRss ----

    private static void rss() {
        String xml = "<rss><channel>"
                + "<item><title><![CDATA[El Gobierno aprueba la subida de las pensiones | Economía]]></title>"
                + "<pubDate>Tue, 08 Dec 2026 08:59:49 GMT</pubDate></item>"
                + "<item><title>Última hora del temporal, en directo</title></item>"
                + "<item><title>Hallan muerto a un hombre en un parque</title></item>"
                + "<item><title>La Lotería de Navidad reparte el Gordo en Madrid &amp; Sevilla</title></item>"
                + "</channel></rss>";
        List<String> h = AskRss.headlines(xml, 3);
        check("calm headlines first", h.size() == 3
                && h.get(0).equals("El Gobierno aprueba la subida de las pensiones")
                && h.get(1).equals("La Lotería de Navidad reparte el Gordo en Madrid & Sevilla")
                && h.get(2).startsWith("Hallan muerto"));
        check("live blog skipped", !String.join("|", h).contains("directo"));
        long now = java.time.ZonedDateTime.parse("2026-12-08T12:00:00Z").toInstant().toEpochMilli();
        check("fresh feed", AskRss.isFresh(xml, now, 2 * 24 * 3_600_000L));
        check("stale feed", !AskRss.isFresh(xml, now + 5L * 24 * 3_600_000L, 2 * 24 * 3_600_000L));
        check("no headlines sentence", AskRss.spoken(Collections.emptyList(), "").startsWith("Ara mateix no puc"));
        check("source with apostrophe", AskRss.spoken(Arrays.asList("Un titular prou llarg", "Un altre titular llarg"),
                "VilaWeb").startsWith("Les notícies de VilaWeb. Primera: Un titular prou llarg."));
        String cdata = "<rss><channel><item><title><![CDATA[La Grossa de Cap d'Any ja té data]]></title>"
                + "<pubDate><![CDATA[Wed, 09 Dec 2026 17:01:05 +0000]]></pubDate></item></channel></rss>";
        check("pubDate inside CDATA (Ara)", AskRss.isFresh(cdata, now, 2 * 24 * 3_600_000L));
    }

    // ---- AskForecast ----

    private static void forecast() {
        eq("clear sky", "serè", AskForecast.sky("clearsky_day"));
        eq("light showers", "ruixats febles", AskForecast.sky("lightrainshowers_night"));
        eq("storm", "tempesta", AskForecast.sky("rainandthunder"));
        eq("unknown symbol", "", AskForecast.sky("whatever"));
    }

    // ---- Helpers ----

    private static void eq(String name, Object expected, Object got) {
        check(name + " (expected «" + expected + "», got «" + got + "»)", expected.equals(got));
    }

    private static void check(String name, boolean ok) {
        checks++;
        if (!ok) {
            failures++;
            System.out.println("FAIL " + name);
        }
    }
}
