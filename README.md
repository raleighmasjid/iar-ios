# IAR for iOS

The iOS app for the [Islamic Association of Raleigh](https://raleighmasjid.org/). It shows prayer times, sends adhan notifications, points to the qibla and carries news from the masjid. It is written in SwiftUI and runs on iOS 17 and later.

## Features

- **Prayer times:** adhan and iqamah times for the coming days, with the Hijri date and a countdown to the next prayer. Taraweeh appears when the schedule includes it.
- **Friday prayers:** the time, speaker and topic of each shift at the Atwater St and Page Rd campuses.
- **Prayer notifications:** can be turned on for each prayer, with a choice of two adhan recordings or silent. The sunrise notification arrives 30 minutes early.
- **Qibla:** a map that shows the direction from any point, and a live compass with haptic feedback.
- **News:** announcements that open inside the app, with a badge for unread ones.
- **Widget:** small and medium Home Screen widgets that count down to the next prayer.
- **Push and in-app messages:** sent through Firebase, with links that open inside the app.
- **Donations and directions:** links to the donation site, and directions to each campus in Apple Maps or Google Maps.

## Getting started

1. Open `iar.xcodeproj` in a version of Xcode that supports the JSON project format (`project.xcproj`). The project is currently built with Xcode 27.3.
2. Download `GoogleService-Info.plist` and save it as `iar/GoogleService-Info.plist`. Git ignores this file, and **the app crashes at launch without it**.
   - In the [Firebase console](https://console.firebase.google.com/), open the masjid's project and go to **Project settings → General → Your apps**. Select the iOS app `com.lemosys.IARMasjid` and download the file.
   - You need access to the masjid's Firebase project. If you don't have it, ask one of the project's owners.
3. Run the `iar` scheme. Xcode fetches the Swift packages.

To run the tests from the command line, use any installed simulator with iOS 18.2 or later:

```bash
xcodebuild test -project iar.xcodeproj -scheme iar -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

The tests run inside the app, so they need `GoogleService-Info.plist` too.

## Architecture

### Targets

| Target | Purpose |
| --- | --- |
| `iar` | The app |
| `IARWidgetExtension` | The Home Screen widget |
| `IARNotificationServiceExtension` | Adds images to Firebase push notifications |
| `IARTests` | Unit tests, written with Swift Testing |

The widget compiles some of the app's source files directly. If it needs another file from `iar/`, add that file to the target in Xcode. The app also compiles the widget's `PrayerTimelineEntry.swift`, so that the tests can reach it.

### Code layout

The app follows MVVM. Views observe view models, and view models get their data from providers.

| Folder in `iar/` | Contents |
| --- | --- |
| `Views` | SwiftUI screens, grouped by tab |
| `View Models` | Screen state and logic |
| `Controllers` | Data providers, notifications, settings and link handling |
| `Models` | App types, with the API's types in `Models/json` |
| `Extensions` | Small helpers |
| `Preview Content` | Mock data and providers for SwiftUI previews |

`PrayerProvider`, `NewsProvider` and `LocationProvider` are protocols, so previews can use mock versions.

### Data and caching

The app loads data at launch, when it returns to the foreground and when the day changes. It shows cached data first, then requests new data if the cache is more than 5 minutes old.

If the prayer schedule can't be fetched, the app and widget keep using the cached one as long as it still has upcoming prayers. The app and widget each save their own copy in an app group, and both read whichever is newer. After a failed fetch, the widget asks to reload within an hour instead of waiting until its entries run out.

Day boundaries and notification times use the masjid's time zone, `America/New_York`, through `Calendar.zonedCalendar`.

### Prayer notifications

Prayer notifications are scheduled on the device and don't depend on push.

- `PrayerNotification` builds the requests and recognizes the ones the app already scheduled.
- `NotificationController` removes requests for prayers that are turned off, then adds the current ones, which replace any with the same identifier. Enabled prayers missing from the schedule keep their pending requests. Updates run one at a time.

iOS allows 64 pending notifications per app. The app schedules up to 60 of the earliest prayers, then adds a reminder to open the app 15 minutes after the last one. Notifications from other sources, such as Firebase, are left alone.

When someone turns on a prayer that has no upcoming times, the app fetches a new schedule. If there are still no times, it shows a warning and keeps the other prayers scheduled.

The schedule is updated whenever the app loads prayer times or a notification setting changes. A background refresh also updates it, at most about once a day, when iOS allows it.

### Dependencies

- [Adhan](https://github.com/batoulapps/adhan-swift) calculates the qibla direction. Prayer times come from the API.
- [Nuke](https://github.com/kean/Nuke) loads images.
- [Firebase](https://github.com/firebase/firebase-ios-sdk) provides push notifications, in-app messages and analytics.

## API

The app reads two public JSON endpoints on `raleighmasjid.org`. Both are `GET` requests with no authentication or parameters. Dates are ISO 8601 with a UTC offset. Fields are required unless marked optional.

### Prayer schedule

`GET https://raleighmasjid.org/API/app/prayer-schedule/`

```json
{
  "prayer_days": [
    {
      "date": "2026-12-25T00:00:00-05:00",
      "hijri": { "day": 16, "month": "Rajab", "month_numeric": 7, "year": 1448 },
      "adhan": {
        "fajr": "2026-12-25T06:07:00-05:00",
        "shuruq": "2026-12-25T07:23:00-05:00",
        "dhuhr": "2026-12-25T12:16:00-05:00",
        "asr": "2026-12-25T14:49:00-05:00",
        "maghrib": "2026-12-25T17:07:00-05:00",
        "isha": "2026-12-25T18:23:00-05:00"
      },
      "iqamah": {
        "fajr": "2026-12-25T06:30:00-05:00",
        "dhuhr": "2026-12-25T13:35:00-05:00",
        "asr": "2026-12-25T15:30:00-05:00",
        "maghrib": "2026-12-25T17:17:00-05:00",
        "isha": "2026-12-25T19:30:00-05:00",
        "taraweeh": null
      }
    }
  ],
  "friday_schedule": [
    {
      "title": "Khutbah title",
      "shift_name": "1st Shift",
      "time": "11:30",
      "campus": "atwater",
      "speaker": "Speaker name",
      "description": "About the speaker",
      "image_url": "https://raleighmasjid.org/path/to/image.jpg"
    }
  ]
}
```

- `iqamah.taraweeh` is optional.
- `time` is shown exactly as sent.
- `campus` is `atwater` or `page`. The app skips Friday prayers at any other campus. **Versions before 3.3.1 may fail to load the whole schedule, including prayer times, if it contains an unknown campus**, so consider them before adding one to the API.
- The app rejects a schedule that has no upcoming prayers.

### News

`GET https://raleighmasjid.org/API/app/news/`

```json
{
  "announcements": {
    "special": null,
    "featured": null,
    "posts": [
      {
        "id": 12345,
        "title": "Post title",
        "date": "2026-12-15T11:24:52-05:00",
        "url": "https://raleighmasjid.org/post/",
        "text": "Short excerpt",
        "image": null
      }
    ]
  }
}
```

- `special` and `featured` are optional and have the same fields as a post. `special` is highlighted at the top of the list, and `featured` is shown first among the posts.
- `image` is optional.
- `id` is used to track which posts have been read.

Both responses can include fields the app doesn't use, such as `events` in the news response.

### Notification links

A push notification can open a page inside the app. Put the address in the message's custom data as `url` or `link`, or use Firebase's own link field. An optional `title` sets the page title; otherwise the notification's title is used.

Push notifications and in-app message actions can both use a normal web address or the `iarmasjid` scheme:

| Link | Opens |
| --- | --- |
| `https://raleighmasjid.org/events` | That page |
| `iarmasjid://raleighmasjid.org/events?title=Events` | `https://raleighmasjid.org/events`, titled "Events" |
| `iarmasjid://open?url=https%3A%2F%2Fraleighmasjid.org%2Fevents` | The address in `url` |

Only `http` and `https` pages can be opened.

To send a test push to one device, copy its FCM registration token from the Xcode console, where the app prints it.
