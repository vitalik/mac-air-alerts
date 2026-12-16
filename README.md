# Air Alerts

Run `make run` with the macOS Command Line Tools installed. Keep `Air Alerts.app` beside a private `.env` file containing `ALERTS_TOKEN=your_token`. Quit the app before rebuilding.

Click the rocket and choose **Вибрати регіон**. The first item in each submenu selects the entire area. The default is Гайсинський район, Вінницька область (37).

Choose **Перевірок за хвилину** for 1, 2, 3 or 4 checks per minute (default 2). The app remembers both settings. It checks [alerts.in.ua](https://devs.alerts.in.ua/) on launch, on wake and after changing regions. HTTP 429 pauses requests for at least 60 seconds, or longer if the server specifies a longer Retry-After in seconds.

Green means no air alert reported, yellow means preliminary threat or partial alert, and red means an active red alert. Hover for the specific status. A rocket without a dot means checking or unavailable. After a failed check, the last color stays visible for up to one minute. The menu and tooltip show “дані застарілі” and the error. Further failures do not extend the minute. Switching regions clears the old color immediately. Data can be delayed. Follow official alerts and sirens.

Regions.tsv contains UID, depth and Ukrainian name from the [API location list](https://docs.google.com/spreadsheets/d/1XnTOzcPHd1LZUrarR1Fk43FUyl8Ae6a6M7pcwDRjNdA/edit). Crimea is placed before Volyn so Volyn's districts stay under Volyn.
