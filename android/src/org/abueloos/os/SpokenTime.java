package org.abueloos.os;

import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Locale;

/**
 * Times and days as people say them in Catalonia, with the traditional quarters
 * («un quart de sis de la tarda», «dos quarts d'una del migdia»), never «17:15».
 * Pure Java (no Context), so it also runs in the JVM self-test.
 */
public final class SpokenTime {
    private static final Locale CATALAN = new Locale("ca", "ES");
    /** Hours as a clock says them: «les dues», «la una». Index 0 and 12 are both «dotze». */
    private static final String[] HOUR_WORDS = {"dotze", "una", "dues", "tres", "quatre", "cinc", "sis", "set",
            "vuit", "nou", "deu", "onze", "dotze"};
    private static final int DAYS_NAMED_BY_WEEKDAY = 6;
    /** Minutes 1-14 as said after «i»: «les cinc i deu», «un quart i tres minuts de sis». */
    private static final String[] MINUTE_WORDS = {"", "un", "dos", "tres", "quatre", "cinc", "sis", "set",
            "vuit", "nou", "deu", "onze", "dotze", "tretze", "catorze"};
    private static final String[] QUARTERS = {"", "un quart", "dos quarts", "tres quarts"};

    /** Part-of-day words for the title bar (one word) and the home band (phrase). */
    public static final String WORD_MORNING = "MATÍ";
    public static final String WORD_MIDDAY = "MIGDIA";
    public static final String WORD_AFTERNOON = "TARDA";
    public static final String WORD_NIGHT = "NIT";
    public static final String PHRASE_MORNING = "AL MATÍ";
    public static final String PHRASE_MIDDAY = "AL MIGDIA";
    public static final String PHRASE_AFTERNOON = "A LA TARDA";
    public static final String PHRASE_NIGHT = "A LA NIT";

    private SpokenTime() {}

    /** «Són les cinc i deu de la tarda. Avui és dimarts, 8 de desembre.» */
    public static String now(Calendar now) {
        // In Catalan the month's format name already carries its preposition: «de desembre», «d’abril».
        String day = new SimpleDateFormat("EEEE, d MMMM", CATALAN).format(now.getTime());
        return timeSentence(now) + " Avui és " + day + ".";
    }

    /** «Són les cinc de la tarda.» / «És la una del migdia.» / «És un quart de sis de la tarda.» */
    public static String timeSentence(Calendar when) {
        return sentence(time(when)) + ".";
    }

    /** «Són les …» or «És …»: «la una» and «un quart» take the singular verb. */
    static String sentence(String time) {
        String verb = time.startsWith("la una") || time.startsWith("un quart") ? "És " : "Són ";
        return verb + time;
    }

    /** «un quart de sis de la tarda», «les dotze del migdia». */
    public static String time(Calendar when) {
        int h = when.get(Calendar.HOUR_OF_DAY);
        int m = when.get(Calendar.MINUTE);
        return clock(h, m) + " " + partOfDayForSpeech(h);
    }

    /**
     * The time without the part of the day: «les cinc», «la una i deu», «un quart de sis»,
     * «dos quarts i cinc d'una», «tres quarts i dos minuts de nou».
     */
    public static String clock(int hour24, int minute) {
        if (minute < 15) {
            String hour = hourWithArticle(hour24);
            return minute == 0 ? hour : hour + " i " + minutesWords(minute);
        }
        int quarters = minute / 15;
        int extra = minute % 15;
        StringBuilder sb = new StringBuilder(QUARTERS[quarters]);
        if (extra > 0) sb.append(" i ").append(minutesWords(extra));
        return sb.append(' ').append(ofHour((hour24 + 1) % 24)).toString();
    }

    /** «la una», «les dues», «les dotze». */
    static String hourWithArticle(int hour24) {
        int h12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
        return h12 == 1 ? "la una" : "les " + HOUR_WORDS[h12];
    }

    /** «de sis», «d'una», «d'onze»: the hour a quarter counts towards. */
    private static String ofHour(int hour24) {
        int h12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
        String w = HOUR_WORDS[h12];
        return (h12 == 1 || h12 == 11 ? "d'" : "de ") + w;
    }

    /** «cinc», «deu», «un minut», «tres minuts»: plain number only for 5 and 10, as people say them. */
    private static String minutesWords(int m) {
        String w = minuteWord(m);
        if (m % 5 == 0) return w;
        return w + (m == 1 ? " minut" : " minuts");
    }

    /** Minutes 1-14 in words («deu»), so a time on screen never mixes words and digits. */
    static String minuteWord(int m) {
        return m >= 1 && m < MINUTE_WORDS.length ? MINUTE_WORDS[m] : String.valueOf(m);
    }

    /** «avui, a les cinc de la tarda», «ahir, a la una del migdia», «dilluns, a un quart de…». */
    public static String whenPhrase(long millis) {
        Calendar when = Calendar.getInstance();
        when.setTimeInMillis(millis);
        return relativeDay(when, Calendar.getInstance()) + ", a " + time(when);
    }

    /** «avui», «ahir», «dilluns» (this past week), «el 30 de novembre», «el 30 de novembre de 2025». */
    public static String relativeDay(Calendar when, Calendar now) {
        int days = daysBetween(when, now);
        if (days == 0) return "avui";
        if (days == 1) return "ahir";
        if (days == -1) return "demà";
        if (days > 1 && days <= DAYS_NAMED_BY_WEEKDAY) {
            return new SimpleDateFormat("EEEE", CATALAN).format(when.getTime());
        }
        boolean sameYear = when.get(Calendar.YEAR) == now.get(Calendar.YEAR);
        String pattern = sameYear ? "d MMMM" : "d MMMM 'de' yyyy";
        return "el " + new SimpleDateFormat(pattern, CATALAN).format(when.getTime());
    }

    /** «MATÍ» 06:00-12:59, «MIGDIA» 13:00-15:29, «TARDA» 15:30-20:59, «NIT» 21:00-05:59. */
    public static String dayPartWord(Calendar when) {
        switch (dayPart(when)) {
            case 0: return WORD_MORNING;
            case 1: return WORD_MIDDAY;
            case 2: return WORD_AFTERNOON;
            default: return WORD_NIGHT;
        }
    }

    /** «AL MATÍ», «AL MIGDIA», «A LA TARDA», «A LA NIT» (same ranges as dayPartWord). */
    public static String dayPartPhrase(Calendar when) {
        switch (dayPart(when)) {
            case 0: return PHRASE_MORNING;
            case 1: return PHRASE_MIDDAY;
            case 2: return PHRASE_AFTERNOON;
            default: return PHRASE_NIGHT;
        }
    }

    /** 0 morning, 1 midday, 2 afternoon, 3 night. */
    private static int dayPart(Calendar when) {
        int minutes = when.get(Calendar.HOUR_OF_DAY) * 60 + when.get(Calendar.MINUTE);
        if (minutes >= 6 * 60 && minutes < 13 * 60) return 0;
        if (minutes >= 13 * 60 && minutes < 15 * 60 + 30) return 1;
        if (minutes >= 15 * 60 + 30 && minutes < 21 * 60) return 2;
        return 3;
    }

    /** «de la nit», «de la matinada», «del matí», «del migdia», «de la tarda», «del vespre». */
    static String partOfDayForSpeech(int hour24) {
        if (hour24 == 0 || hour24 >= 21) return "de la nit";
        if (hour24 <= 5) return "de la matinada";
        if (hour24 <= 11) return "del matí";
        if (hour24 <= 14) return "del migdia";
        if (hour24 <= 19) return "de la tarda";
        return "del vespre";
    }

    private static int daysBetween(Calendar when, Calendar now) {
        Calendar a = startOfDay(when);
        Calendar b = startOfDay(now);
        long diff = b.getTimeInMillis() - a.getTimeInMillis();
        return (int) Math.round(diff / 86_400_000.0);
    }

    private static Calendar startOfDay(Calendar c) {
        Calendar d = (Calendar) c.clone();
        d.set(Calendar.HOUR_OF_DAY, 0);
        d.set(Calendar.MINUTE, 0);
        d.set(Calendar.SECOND, 0);
        d.set(Calendar.MILLISECOND, 0);
        return d;
    }
}
