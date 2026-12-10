package org.abueloos.os;

import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;

/**
 * PREGUNTAR: the sentences it says, in plain Catalan for someone of 85. Pure Java (no Android)
 * and with the clock passed in, so every sentence is unit-tested on the JVM.
 */
final class AskSayings {
    /** Months with the preposition they take after the day: «8 de desembre», «3 d'abril». */
    private static final String[] MONTHS_OF = {"de gener", "de febrer", "de març", "d'abril", "de maig",
            "de juny", "de juliol", "d'agost", "de setembre", "d'octubre", "de novembre", "de desembre"};
    private static final String[] WEEKDAYS = {"dilluns", "dimarts", "dimecres", "dijous", "divendres", "dissabte",
            "diumenge"};

    /** A medicine reminder for today: its time, what it is and whether she already said she took it. */
    static final class Pill {
        final int hour;
        final int minute;
        final String title;
        final boolean confirmed;
        final boolean fasting;

        Pill(int hour, int minute, String title, boolean confirmed, boolean fasting) {
            this.hour = hour;
            this.minute = minute;
            this.title = title == null ? "" : title.trim();
            this.confirmed = confirmed;
            this.fasting = fasting;
        }
    }

    /** A pending missed call or message, as the home screen card shows it. */
    static final class Notice {
        final boolean call;
        final String who;
        final String timeHm;
        final int count;
        final String body;

        Notice(boolean call, String who, String timeHm, int count, String body) {
            this.call = call;
            this.who = who == null || who.trim().isEmpty() ? "un número desconegut" : who.trim();
            this.timeHm = timeHm == null ? "" : timeHm;
            this.count = Math.max(1, count);
            this.body = body == null ? "" : body.trim();
        }
    }

    private AskSayings() {}

    // ---- Time and date ----

    /** "Són les cinc en punt de la tarda.", "És un quart de sis de la tarda.", "Són les dotze de la nit." */
    static String spokenTime(int hour24, int minute) {
        StringBuilder sb = new StringBuilder(SpokenTime.sentence(SpokenTime.clock(hour24, minute)));
        if (minute == 0 && hour24 != 0 && hour24 != 12) sb.append(" en punt");
        return sb.append(' ').append(SpokenTime.partOfDayForSpeech(hour24)).append('.').toString();
    }

    /** "Avui és dimarts, 8 de desembre de 2026." plus the holiday of today or tomorrow, if any. */
    static String spokenDate(LocalDate today) {
        StringBuilder sb = new StringBuilder("Avui és ").append(dayName(today)).append(", ")
                .append(today.getDayOfMonth()).append(' ').append(MONTHS_OF[today.getMonthValue() - 1])
                .append(" de ").append(today.getYear()).append('.');
        String h = holiday(today);
        if (h != null) {
            sb.append(" Avui és festa: ").append(h).append('.');
        } else {
            String t = holiday(today.plusDays(1));
            if (t != null) sb.append(" Demà és festa: ").append(t).append('.');
        }
        return sb.toString();
    }

    static String dayName(LocalDate d) {
        return WEEKDAYS[d.getDayOfWeek().getValue() - 1];
    }

    /** "Bon dia" until 13:59, "Bona tarda" until 20:59, then "Bona nit". */
    static String greeting(int hour24) {
        if (hour24 >= 6 && hour24 < 14) return "Bon dia";
        if (hour24 >= 14 && hour24 < 21) return "Bona tarda";
        return "Bona nit";
    }

    // ---- Holidays in Catalonia (the fixed ones, plus Good Friday and Easter Monday) ----

    /** Name of the holiday on that day, or null. Local holidays (the town's festa major) are not included. */
    static String holiday(LocalDate d) {
        int m = d.getMonthValue();
        int day = d.getDayOfMonth();
        if (m == 1 && day == 1) return "Cap d'Any";
        if (m == 1 && day == 6) return "el dia de Reis";
        if (m == 5 && day == 1) return "el dia del Treball";
        if (m == 6 && day == 24) return "Sant Joan";
        if (m == 8 && day == 15) return "l'Assumpció";
        if (m == 9 && day == 11) return "la Diada";
        if (m == 10 && day == 12) return "el Pilar";
        if (m == 11 && day == 1) return "Tots Sants";
        if (m == 12 && day == 6) return "el dia de la Constitució";
        if (m == 12 && day == 8) return "la Puríssima";
        if (m == 12 && day == 25) return "Nadal";
        if (m == 12 && day == 26) return "Sant Esteve";
        LocalDate easter = easterSunday(d.getYear());
        if (d.equals(easter.minusDays(2))) return "Divendres Sant";
        if (d.equals(easter.plusDays(1))) return "dilluns de Pasqua";
        return null;
    }

    /** Gregorian Easter Sunday (anonymous Gregorian algorithm, Meeus/Jones/Butcher). */
    static LocalDate easterSunday(int year) {
        int a = year % 19;
        int b = year / 100;
        int c = year % 100;
        int d = b / 4;
        int e = b % 4;
        int f = (b + 8) / 25;
        int g = (b - f + 1) / 3;
        int h = (19 * a + b - d - g + 15) % 30;
        int i = c / 4;
        int k = c % 4;
        int l = (32 + 2 * e + 2 * i - h - k) % 7;
        int m = (a + 11 * h + 22 * l) / 451;
        int month = (h + l - 7 * m + 114) / 31;
        int day = ((h + l - 7 * m + 114) % 31) + 1;
        return LocalDate.of(year, month, day);
    }

    // ---- Medicines ----

    /** Today's reminders, in time order, saying which ones she already confirmed. */
    static String pills(List<Pill> today, LocalDateTime now) {
        if (today.isEmpty()) return "Avui no tens cap avís de medicines apuntat.";
        List<String> parts = new ArrayList<>();
        for (Pill p : today) {
            String when = "a " + clock(p.hour, p.minute);
            boolean past = p.hour * 60 + p.minute <= now.getHour() * 60 + now.getMinute();
            if (p.fasting) {
                parts.add(capitalize(when) + ", " + p.title + ": recorda que has d'anar en dejú");
            } else if (p.confirmed) {
                parts.add(capitalize(when) + ", " + p.title + ": ja em vas dir que te l'havies presa");
            } else if (past) {
                parts.add(capitalize(when) + ", " + p.title + ": no em consta que te l'hagis presa");
            } else {
                parts.add(capitalize(when) + ", " + p.title + ": encara no et toca");
            }
        }
        String head = today.size() == 1 ? "Avui tens un avís. " : "Avui tens " + today.size() + " avisos. ";
        String tail = anyMissed(today, now)
                ? " Si tens dubtes, no te'n prenguis cap més sense preguntar a la teva família." : "";
        return head + String.join(". ", parts) + "." + tail;
    }

    private static boolean anyMissed(List<Pill> today, LocalDateTime now) {
        for (Pill p : today) {
            if (!p.fasting && !p.confirmed && p.hour * 60 + p.minute <= now.getHour() * 60 + now.getMinute()) {
                return true;
            }
        }
        return false;
    }

    /** "les nou", "dos quarts de quatre", "la una i deu": the time without the part of day, for lists. */
    static String clock(int hour24, int minute) {
        return SpokenTime.clock(hour24, minute);
    }

    // ---- Missed calls and messages ----

    static String notices(List<Notice> list, int maxBodies) {
        if (list.isEmpty()) return "No tens trucades perdudes ni missatges nous.";
        List<String> parts = new ArrayList<>();
        int bodies = 0;
        for (Notice n : list) {
            if (n.call) {
                String times = n.count > 1 ? n.count + " trucades perdudes" : "una trucada perduda";
                parts.add("Tens " + times + " " + of(n.who) + (n.timeHm.isEmpty() ? "" : ", a les " + n.timeHm));
            } else if (bodies < maxBodies && !n.body.isEmpty()) {
                bodies++;
                parts.add("Missatge " + of(n.who) + ". Diu: " + n.body);
            } else {
                parts.add("Tens un missatge " + of(n.who));
            }
        }
        return String.join(". ", parts) + ". Per tornar la trucada, toca l'avís de l'inici.";
    }

    /** One short line for the day summary: "Tens 2 trucades perdudes i 1 missatge." or "". */
    static String noticesShort(List<Notice> list) {
        int calls = 0;
        int msgs = 0;
        for (Notice n : list) {
            if (n.call) calls += n.count;
            else msgs++;
        }
        if (calls == 0 && msgs == 0) return "";
        List<String> parts = new ArrayList<>();
        if (calls > 0) parts.add(calls == 1 ? "una trucada perduda" : calls + " trucades perdudes");
        if (msgs > 0) parts.add(msgs == 1 ? "un missatge" : msgs + " missatges");
        return "Tens " + String.join(" i ", parts) + ". Si vols, digues «missatges» i te'ls llegeixo.";
    }

    /** «de Joan», «d'Anna», «d'un número desconegut»: Catalan drops the e before a vowel or h + vowel. */
    static String of(String who) {
        String w = who == null ? "" : who.trim();
        String bare = java.text.Normalizer.normalize(w.toLowerCase(java.util.Locale.ROOT),
                java.text.Normalizer.Form.NFD).replaceAll("\\p{M}+", "");
        if (bare.startsWith("h")) bare = bare.substring(1);
        boolean vowel = !bare.isEmpty() && "aeiou".indexOf(bare.charAt(0)) >= 0;
        return (vowel ? "d'" : "de ") + w;
    }

    // ---- Help texts ----

    static String capabilities(String name) {
        return (name.isEmpty() ? "" : name + ", ") + "em pots demanar: l'hora, quin dia és, el temps, les notícies, "
                + "les teves medicines d'avui, els teus missatges, trucar a la teva família, la llanterna, la ràdio "
                + "o on ets. Toca el botó verd i digues-m'ho amb les teves paraules.";
    }

    static String fallback() {
        return "Això no ho sé fer. Et puc dir l'hora, el temps i les notícies, "
                + "recordar-te les medicines, trucar a la teva família, encendre la llanterna o dir-te on ets. "
                + "Toca el botó verd i demana-m'ho.";
    }

    static String capitalize(String s) {
        return s.isEmpty() ? s : Character.toUpperCase(s.charAt(0)) + s.substring(1);
    }
}
