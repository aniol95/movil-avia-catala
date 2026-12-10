package org.abueloos.os;

import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * PREGUNTAR: turns the MET Norway hourly forecast into plain Catalan with practical advice
 * (umbrella when it rains, coat below 12 degrees). Pure Java: the Android side parses the JSON
 * into {@link Point}s, everything here is unit-tested on the JVM. Times are UTC in the data and
 * the day is the Madrid day.
 */
final class AskForecast {
    static final ZoneId MADRID = ZoneId.of("Europe/Madrid");
    /** Below this the advice is to put a coat on (brief: coat if < 12 C). */
    static final int COAT_BELOW_C = 12;
    static final int VERY_COLD_BELOW_C = 5;
    static final int HOT_FROM_C = 32;
    /** Rain in an hour that counts (mm); drizzle under this is ignored. */
    static final double RAIN_MM = 0.2;
    private static final int DAY_FROM_HOUR = 8;
    private static final int DAY_UNTIL_HOUR = 21;

    /** One forecast hour: start (epoch ms, UTC), temperature, rain in that hour (mm) and MET symbol code. */
    static final class Point {
        final long epochMs;
        final double tempC;
        final double rainMm;
        final String symbol;

        Point(long epochMs, double tempC, double rainMm, String symbol) {
            this.epochMs = epochMs;
            this.tempC = tempC;
            this.rainMm = rainMm;
            this.symbol = symbol == null ? "" : symbol;
        }
    }

    /** What one day looks like: min/max, main sky, whether and when it rains, and the hour now. */
    static final class Day {
        final int min;
        final int max;
        final String sky;
        final String rainWhen;   // "" when it does not rain
        final boolean snow;
        final boolean storm;
        final Integer nowTemp;   // null for tomorrow
        final String nowSky;

        Day(int min, int max, String sky, String rainWhen, boolean snow, boolean storm, Integer nowTemp, String nowSky) {
            this.min = min;
            this.max = max;
            this.sky = sky;
            this.rainWhen = rainWhen;
            this.snow = snow;
            this.storm = storm;
            this.nowTemp = nowTemp;
            this.nowSky = nowSky;
        }

        boolean rains() {
            return !rainWhen.isEmpty();
        }
    }

    private AskForecast() {}

    // ---- Symbols ----

    /** MET Norway symbol code ("lightrainshowers_day") in plain Catalan ("ruixats febles"). */
    static String sky(String symbol) {
        String s = symbol.replace("_day", "").replace("_night", "").replace("_polartwilight", "");
        if (s.contains("thunder")) return "tempesta";
        if (s.contains("sleet")) return "aiguaneu";
        if (s.contains("snow")) return s.startsWith("heavy") ? "molta neu" : "neu";
        if (s.contains("rainshowers")) return s.startsWith("light") ? "ruixats febles" : "ruixats";
        if (s.contains("rain")) {
            if (s.startsWith("light")) return "pluja feble";
            return s.startsWith("heavy") ? "pluja forta" : "pluja";
        }
        switch (s) {
            case "clearsky": return "serè";
            case "fair": return "gairebé serè";
            case "partlycloudy": return "núvols i clarianes";
            case "cloudy": return "ennuvolat";
            case "fog": return "boira";
            default: return "";
        }
    }

    private static boolean isWet(String symbol) {
        return symbol.contains("rain") || symbol.contains("sleet") || symbol.contains("snow") || symbol.contains("thunder");
    }

    // ---- Summarising a day ----

    /** The day of {@code date} (Madrid), from {@code nowMs} on when it is today; null without data. */
    static Day summarize(List<Point> points, LocalDate date, long nowMs) {
        List<Point> hours = new ArrayList<>();
        Point current = null;
        for (Point p : points) {
            ZonedDateTime t = Instant.ofEpochMilli(p.epochMs).atZone(MADRID);
            if (!t.toLocalDate().equals(date)) continue;
            if (p.epochMs + 3_600_000L <= nowMs) continue; // that hour is over
            hours.add(p);
            if (current == null) current = p;
        }
        if (hours.isEmpty()) return null;
        boolean isToday = Instant.ofEpochMilli(nowMs).atZone(MADRID).toLocalDate().equals(date);
        double min = Double.MAX_VALUE;
        double max = -Double.MAX_VALUE;
        Map<String, Integer> skyCount = new HashMap<>();
        boolean morning = false;
        boolean afternoon = false;
        boolean night = false;
        boolean snow = false;
        boolean storm = false;
        for (Point p : hours) {
            int h = Instant.ofEpochMilli(p.epochMs).atZone(MADRID).getHour();
            min = Math.min(min, p.tempC);
            max = Math.max(max, p.tempC);
            boolean daytime = h >= DAY_FROM_HOUR && h < DAY_UNTIL_HOUR;
            if (daytime || hours.size() < 4) skyCount.merge(sky(p.symbol), 1, Integer::sum);
            if (p.rainMm >= RAIN_MM || isWet(p.symbol)) {
                if (h >= 7 && h < 14) morning = true;
                else if (h >= 14 && h < 21) afternoon = true;
                else night = true;
            }
            snow |= p.symbol.contains("snow") || p.symbol.contains("sleet");
            storm |= p.symbol.contains("thunder");
        }
        String sky = mostCommon(skyCount);
        return new Day((int) Math.round(min), (int) Math.round(max), sky, rainWhen(morning, afternoon, night),
                snow, storm, isToday ? (int) Math.round(current.tempC) : null, isToday ? sky(current.symbol) : "");
    }

    private static String mostCommon(Map<String, Integer> counts) {
        String best = "";
        int n = 0;
        for (Map.Entry<String, Integer> e : counts.entrySet()) {
            if (!e.getKey().isEmpty() && e.getValue() > n) {
                best = e.getKey();
                n = e.getValue();
            }
        }
        return best;
    }

    private static String rainWhen(boolean morning, boolean afternoon, boolean night) {
        if (morning && afternoon) return "tot el dia";
        if (morning) return "al matí";
        if (afternoon) return "a la tarda";
        if (night) return "a la nit";
        return "";
    }

    // ---- Sentences ----

    /** Full answer for "quin temps fa?" (today) or "i demà?" (tomorrow). */
    static String spoken(Day d, boolean tomorrow, String place) {
        if (d == null) return "Ara mateix no tinc el temps. Torna-ho a provar d'aquí a una estona.";
        String where = place == null || place.isEmpty() ? "" : " a " + place;
        StringBuilder sb = new StringBuilder();
        if (tomorrow) {
            sb.append("Demà").append(where).append(": ").append(skyOr(d.sky, "temps variable"))
                    .append(", amb una màxima de ").append(d.max).append(" graus i una mínima de ").append(d.min)
                    .append(". ");
        } else {
            sb.append("Ara").append(where).append(" fa ").append(d.nowTemp).append(" graus");
            if (!d.nowSky.isEmpty()) sb.append(" i ").append(nowClause(d.nowSky));
            sb.append(". El que queda d'avui, entre ").append(d.min).append(" i ").append(d.max).append(" graus. ");
        }
        sb.append(rainSentence(d, tomorrow)).append(' ').append(advice(d, tomorrow));
        return sb.toString().trim();
    }

    /** One sentence for the day summary: "El temps d'avui: núvols i clarianes, entre 3 i 14 graus; no plourà." */
    static String oneLine(Day d) {
        if (d == null) return "";
        String rain = d.rains() ? "plourà " + d.rainWhen : "no plourà";
        return "El temps d'avui: " + skyOr(d.sky, "variable") + ", entre " + d.min + " i " + d.max
                + " graus; " + rain + ". " + advice(d, false);
    }

    private static String rainSentence(Day d, boolean tomorrow) {
        String when = tomorrow ? "Demà" : "Avui";
        if (d.storm) return "Pot haver-hi tempesta " + d.rainWhen + ".";
        if (d.snow) return "Pot nevar " + d.rainWhen + ".";
        if (d.rains()) return "Plourà " + d.rainWhen + ".";
        return when + " no plourà.";
    }

    /** Umbrella if it rains, coat below 12 degrees, water if it is very hot; "" when nothing applies. */
    static String advice(Day d, boolean tomorrow) {
        List<String> tips = new ArrayList<>();
        if (d.rains() || d.snow || d.storm) tips.add("agafa el paraigua si surts");
        int coldest = d.nowTemp == null || tomorrow ? d.min : Math.min(d.nowTemp, d.max);
        if (coldest < VERY_COLD_BELOW_C) tips.add("abriga't molt, que fa molt de fred");
        else if (coldest < COAT_BELOW_C) tips.add("posa't l'abric, que fa fresca");
        if (d.max >= HOT_FROM_C) tips.add("beu aigua i no surtis a les hores de més sol");
        if (tips.isEmpty()) return "";
        return AskSayings.capitalize(String.join(" i ", tips)) + ".";
    }

    private static String skyOr(String sky, String other) {
        return sky.isEmpty() ? other : sky;
    }

    /** What the sky is doing now: "serè" -> "està serè"; "boira" -> "hi ha boira"; "pluja" -> "plou". */
    private static String nowClause(String sky) {
        if (sky.contains("pluja") || sky.contains("ruixats")) return "plou";
        if (sky.equals("neu") || sky.equals("molta neu")) return "neva";
        if (sky.equals("aiguaneu")) return "cau aiguaneu";
        if (sky.equals("núvols i clarianes") || sky.equals("boira") || sky.equals("tempesta")) return "hi ha " + sky;
        return "està " + sky;
    }
}
