# Regional availability and languages

Investigation [#30](https://github.com/PhilJordan18/Tied/issues/30). Observed on 2026-12-16, from Canada.

The question: what Tied can know and show about **where** a title can be watched (Canada and France) and in **which audio and subtitle languages**, and from which source. This document is a **recommendation**; Philippe records the decision on #30.

## 1. Scope and states

**Sample, fixed by Philippe.**
- *Haikyu!!*: season 1 and the last season (S4 "To the Top", two parts).
- *86*: part 1 and part 2.
- *I Want to Eat Your Pancreas*: the animated film (TMDB movie `504253`).
- Countries: Canada (CA) and France (FR).

**State of an offer** (provider × item × country). This rule was [posted on #30](https://github.com/PhilJordan18/Tied/issues/30#issuecomment-7762970943) before the first query.

| State | Assigned only when |
|---|---|
| **available** | A source positively lists the offer for that country (an API response, or the provider's own page viewed for that country), with the date. |
| **confirmed unavailable** | The provider's own page, for that country, **explicitly** says the item is not available there. |
| **unknown** | Every other case: absent from an API response, absent from a search, a page that cannot be viewed, a check that was blocked or not done. |

An absence in an API is never "unavailable". No offer in this sample reached **confirmed unavailable**.

**Languages** are recorded separately for audio and for subtitles, per offer, and only at the granularity the source states. A language that is not listed is **unknown**, not absent.

## 2. Method

| Source | How it was used | Granularity it gives |
|---|---|---|
| TMDB `watch/providers` (data from JustWatch) | API, server-side read token, never displayed. Endpoints: series, season and movie. | Provider and offer type (`flatrate`, `ads`, `rent`, `buy`, `free`) per country, **per series or per season**. No parts, no episodes, no languages. |
| Crunchyroll, Canadian site | Pages opened by hand, no account, cookies refused | Episodes listed per season; audio and subtitles **per series** |
| Netflix, Canadian site | Title page opened by hand through the TMDB "where to watch" link, no account, cookies refused | Seasons listed; audio and subtitles **per title** |
| French provider sites | Not viewable from Canada without a VPN; not attempted | — |

Raw responses are kept outside the repository. Constraints respected:
- no sign-in, no new account, no subscription, no purchase, no VPN;
- no scripted extraction from provider pages.

## 3. Blocker: Crunchyroll's updated terms

- **When.** On 2026-12-16, every Crunchyroll page showed a dialog announcing updated Terms of Service. The dialog states that continuing means agreeing to them.
- **What it blocked.** The season selector, so the last season of *Haikyu!!* could not be checked on Crunchyroll.
- **What happened.** In the in-app browser, without an account, the dialog's "Continue" button was clicked once, after Philippe first approved accepting the terms. Philippe then decided to **leave the new terms pending** and to accept no contractual commitment in his name. Browsing of Crunchyroll stopped there.
- **Effect on the evidence.** Nothing observed on Crunchyroll after that click is used here. The Crunchyroll results below were all observed **before** it.
- **Consequence.** *Haikyu!!* S4 on Crunchyroll stays **unknown** in Canada and in France.

## 4. Results

### 4.1 Offers

"TMDB" means TMDB `watch/providers`, from JustWatch data, fetched 2026-12-16. Offer type: `flatrate` (included in a subscription) unless stated otherwise.

| Item | Country | Provider | State | Source | Granularity |
|---|---|---|---|---|---|
| *Haikyu!!* S1 | CA | Netflix | available | TMDB season 1; Netflix page lists the season | season |
| | CA | Netflix Standard with Ads | available | TMDB season 1 | season |
| | CA | Crunchyroll | available | TMDB season 1; Crunchyroll page lists S1 E1–E25 | season, episodes on Crunchyroll |
| | CA | Crunchyroll Amazon Channel | available | TMDB season 1 | season |
| | CA | Tencent Video | available | TMDB season 1 | season |
| | FR | Crunchyroll | available | TMDB season 1 | season |
| | FR | ADN (Animation Digital Network) | available | TMDB season 1 | season |
| | FR | ADN Amazon Channel | available | TMDB season 1 | season |
| | FR | Crunchyroll Amazon Channel | available | TMDB season 1 | season |
| *Haikyu!!* S4, both parts | CA | Netflix | available | TMDB season 4; Netflix page lists "Haikyu!! TO THE TOP" | season (parts not stated) |
| | CA | Netflix Standard with Ads | available | TMDB season 4 | season |
| | CA | Crunchyroll Amazon Channel | available | TMDB season 4 | season |
| | CA | **Crunchyroll** | **unknown** | Absent from TMDB season 4 although present for the series; the hand check was blocked (§3) | — |
| | FR | ADN | available | TMDB season 4 | season |
| | FR | ADN Amazon Channel | available | TMDB season 4 | season |
| | FR | Crunchyroll Amazon Channel | available | TMDB season 4 | season |
| | FR | **Crunchyroll** | **unknown** | Absent from TMDB season 4; no hand check from Canada | — |
| *86* part 1 and part 2 | CA | Crunchyroll | available | TMDB season 1; Crunchyroll page lists E1–E15 in one list (E12–E15 belong to part 2) | season; both parts seen on Crunchyroll |
| | CA | Crunchyroll Amazon Channel | available | TMDB season 1 | season (parts not stated) |
| | FR | Crunchyroll | available | TMDB season 1 | season (parts not stated) |
| | FR | ADN, `flatrate` and `ads` | available | TMDB season 1 | season (parts not stated) |
| | FR | ADN Amazon Channel | available | TMDB season 1 | season (parts not stated) |
| | FR | Crunchyroll Amazon Channel | available | TMDB season 1 | season (parts not stated) |
| Film `504253` | CA | any | **unknown** | No CA entry in TMDB (8 other countries have one); no hand check | — |
| | FR | any | **unknown** | No FR entry in TMDB; no hand check | — |

**Observations:**
- **A series-level offer must not be copied to every season.** In Canada, TMDB lists Crunchyroll for the *Haikyu!!* series and for season 1, but not for season 4. Tied must store offers per season, and fall back to **unknown** when only the series is known.
- **No source gives offers per part.** TMDB merges the two parts of a season. For a part, Tied can only inherit the season's state, and must label it as such.
- **Season numbering differs by provider.** This confirms #31: map offers to Tied segments, never to a provider's season number.
  - On Netflix, *Haikyu!!* has four seasons and "To the Top" is the fourth.
  - On Crunchyroll, the season list numbers "To the Top" as S5 and adds the compilation films as their own entry. This was seen in the selector after the click of §3, so it is not used as evidence.

### 4.2 Languages per offer

| Item | Country | Offer | Audio | Subtitles | Granularity |
|---|---|---|---|---|---|
| *Haikyu!!* | CA | Crunchyroll | Japanese, English, Catalan, German, Spanish (Latin America), Spanish (Spain), French, Italian, Portuguese (Brazil) | English, German, Spanish (Latin America), Spanish (Spain), French, Italian, Portuguese (Brazil), Portuguese (Portugal) | **series**: not stated per season |
| *Haikyu!!* | CA | Netflix | Japanese (original) | English, Japanese | **title**: not stated per season |
| *86* | CA | Crunchyroll | Japanese, English, German, Spanish (Latin America), French, Portuguese (Brazil), Russian | English, Indonesian, Malay, German, Spanish (Latin America), Spanish (Spain), French, Italian, Portuguese (Brazil), Vietnamese, Russian, Arabic, Chinese (Simplified), Chinese (Traditional), Thai | **series** |
| every item | CA | all other offers | unknown | unknown | — |
| every item | FR | every offer | unknown | unknown | — |
| Film | CA, FR | — | unknown | unknown | — |

**What this means.**
- The French audio listed for *Haikyu!!* on Crunchyroll is stated **for the series**. It does not prove a French dub of season 4.
- An English dub is not listed on Netflix Canada. That is **unknown**, not "no English dub".

## 5. Sources and alternatives

These rows were read on the providers' official pages on 2026-12-16. No account was created.

| Source | Countries | Languages per offer | Access | Cost | Storage and attribution |
|---|---|---|---|---|---|
| **TMDB `watch/providers`** (JustWatch data) | CA and FR present | **No** | Already used, with the read token of #29 | Free; commercial use needs a TMDB agreement (#29) | Must credit **JustWatch** as the source; access can be revoked for non-compliance. The TMDB 6-month rule applies (#29). |
| **JustWatch Partner API** | `en_CA`, `fr_FR` | Not stated in the pages read | Contract required, then a partner token | Not published; data-partner sales contact | Branded link required next to every "where to watch" widget. The Terms of Use page returned 404, so scraping rules were **unread**. |
| **Movie of the Night**, Streaming Availability API | 70 countries; CA yes; FR listed with 27 services (count not quoted verbatim) | **Yes**, per streaming option (ISO 639-2), with closed-caption information | **Requires an account** (free plan without payment details) | Free: 1,000 requests a month. Then $59, $99 and $299 a month (20,000, 100,000 and 500,000 requests). Hard quota, no overage fees. | Commercial use allowed on every plan, free included. Caching allowed "as long as you need". Attribution required if shown publicly; its detailed terms were not read. |
| **Watchmode** | 54 countries; CA and FR | **No** language fields in the documented response | Requires an account | Free: 2,500 credits a month, non-commercial, attribution, up to 3 countries. Commercial plans $349 and $599 a month. | Free plan: refresh or delete cached data within **30 days**. Paid plans: keep the data while subscribed. |

The detailed attribution terms of Movie of the Night and Watchmode's terms page (`api.watchmode.com/tc`) were **not read**.

## 6. Recommendation

1. **M1 (personal, free use).** Use TMDB `watch/providers`, server-side, **per season**, and credit JustWatch.
   - A season with no entry shows **unknown**. A part inherits its season's state and is labelled "per season".
   - Never show "not available" on the strength of an API absence.
   - This fits the design rule: no "available for the room" badge unless every row is known (`docs/design/notes.md`, viewing-country board).
2. **Languages: unknown by default.** No free source that needs no account gives audio and subtitles per offer and per season.
   - Tied shows languages only when a source states them, and says at what level (series or title).
   - Otherwise it shows "unknown", using the existing vocabulary *Non renseigné · Unknown*.
3. **If languages per offer become a product requirement,** Movie of the Night is the only source read that provides them. It allows commercial use on its free tier.
   - It needs a **new account**, which this card was not allowed to create, and its attribution terms are still unread.
   - **Philippe decides.**
4. **Crunchyroll's updated terms stay pending** (§3). No hand check of Crunchyroll should be made in Philippe's name until he decides otherwise.

## 7. Confirmed, unknown, allowed to store

### 7.1 Confirmed (2026-12-16)

- Every **available** row of §4.1, at the granularity stated.
- TMDB gives offers per series and per season, never per part or per episode, and never languages.
- A series-level offer can be missing at season level (Crunchyroll, *Haikyu!!* S4, Canada).
- Crunchyroll and Netflix state languages per series or per title, not per season.

### 7.2 Unknown

- Every **unknown** row of §4.1 and §4.2, including:
  - Crunchyroll for *Haikyu!!* S4 (blocked, §3);
  - the film in both countries;
  - every language in France.
- Offers **per part** for both series.
- How long each offer lasts: offers change over time, and no end date was given.
- The JustWatch Terms of Use (page 404), and whether JustWatch data may be used beyond what TMDB allows.
- Whether Movie of the Night's language data covers France and these titles. This cannot be checked without an account.

### 7.3 Allowed to store

| Data | Duration | Condition |
|---|---|---|
| TMDB `watch/providers` values in this document | Until **2027-06-16** (6 months), then refresh or remove | TMDB terms §1.C, with JustWatch credited. Tracked in [#117](https://github.com/PhilJordan18/Tied/issues/117), owned by Philippe. |
| Values read by hand on Crunchyroll and Netflix (§4) | No licence grants storage | Kept here as dated evidence of a check, not as catalog data. Removed with the TMDB values on 2027-06-16 at the latest. |
| Offers in the app (later) | Per the source chosen in §6 | TMDB: 6 months at most. Watchmode free plan: 30 days. Movie of the Night: no limit stated. |

## 8. Replay

API, with the read token in a header, server-side:

```text
GET https://api.themoviedb.org/3/tv/60863/watch/providers
GET https://api.themoviedb.org/3/tv/60863/season/1/watch/providers
GET https://api.themoviedb.org/3/tv/60863/season/4/watch/providers
GET https://api.themoviedb.org/3/tv/100565/watch/providers
GET https://api.themoviedb.org/3/tv/100565/season/1/watch/providers
GET https://api.themoviedb.org/3/movie/504253/watch/providers
```

Read `results.CA` and `results.FR`. A missing key means **unknown**.

By hand, without an account:
- `https://www.netflix.com/ca/title/80090673`: season list, then *More details* for audio and subtitles.
- The Crunchyroll pages `/series/GY8VM8MWY/haikyu` and `/series/GVDHX8DM5/86-eighty-six`. **Do not do this** while Philippe keeps the updated terms pending (§3).
