# Home Screen playback widget

The iPhone widget supports the small (2 × 2) and medium (4 × 2) system families.
Both show the current song's artwork, title and artist. The small layout uses an
enlarged record cover and one line of `Title - Artist`, with trailing ellipsis
when the text does not fit. It has Like, Play/Pause and Next controls. Loading
and error messages temporarily replace the compact information line. The medium
layout places a larger record cover on the left, song information on the right,
and Previous, Play/Pause, Next and Like controls beneath the information. A liked
heart is solid red; an unliked heart has a white outline.

- Play resumes the phone's actual queue at its saved position, including shuffle
  order and repeat mode. It does not rebuild the source playlist.
- Controls run in the background. Tapping the artwork, title or background opens
  `melox://now-playing` and presents the current player without starting a new queue.
- Next starts the next track even if the current track was paused. It is disabled
  at the end of a queue when no repeat, roaming or autoplay continuation is available.
- Previous follows the app's previous-track/restart preference and starts playback
  when paused or cold. At the start of a non-repeating queue it restarts the current song.
- Like applies to the displayed song. An out-of-date widget must refresh rather
  than accidentally like a different song. The control is disabled for signed-out
  accounts, local/custom-source tracks and podcast programs.
- An empty queue offers an Open MeloX action. Network and favorite failures keep
  the queue and show a short retry message. Playback uses the app's existing
  downloaded-source and source-resolution logic.

## Background execution and state

`PlaybackRuntime` owns one player for both SwiftUI and `AudioPlaybackIntent`.
The `MELOX_APP` compilation condition enables the intent's handler in the app
target; the extension uses the same intent declaration without linking the app's
audio engine or account services.

A background intent restores queue metadata before handling its command. Only
Play, Previous and Next load audio. In particular, liking a song after a cold launch does
not start audio. Concurrent restore requests await the same task, and widget
commands execute in order. An explicit widget action takes precedence over the
optional automatic heart-mode launch setting.

The app continues to own `player.playbackSnapshot`. Pause and backgrounding take
an additional checkpoint from the audio engine's clock. Periodic snapshots cover
unexpected termination, although the very last unsaved moments can be lost if
iOS kills the process without a final callback.

The existing app and widget App Group contains only a small, atomically written
`PlaybackWidget/state.json` display snapshot. It includes a downsampled cover,
not account cookies or the full queue. The group identifier follows the app's
bundle identifier (`group.<app bundle ID>`), stripping the existing `.LyricsWidget`
suffix in the extension. Keep both targets' App Group entitlements consistent
when customizing signing.

Timeline reloads are requested for song, transport, artwork and favorite changes,
not for every playback clock tick. iOS controls when a Home Screen snapshot is
rendered, so its icon can remain stale after an abrupt process termination until the next
refresh or interaction.
Play/Pause always consults the real engine; on a cold launch it resumes instead
of trying to pause a player that no longer exists.

## Validation

Run the standalone checks from the repository root:

```sh
swiftc -parse-as-library -swift-version 5 \
  MeloXLocalization/AppLanguage.swift MeloXLocalization/L10n.swift \
  MeloX/Core/Playback/Queue/PlaybackQueue.swift \
  MeloX/Core/Playback/Queue/PlaybackPersistence.swift \
  MeloXPlaybackWidgetShared/PlaybackWidgetState.swift \
  MeloXPlaybackWidgetShared/PlaybackWidgetStore.swift \
  Tests/Playback/PlaybackWidgetChecks.swift -o /tmp/MeloXPlaybackWidgetChecks
/tmp/MeloXPlaybackWidgetChecks
python3 Tools/Tests/test_playback_song_switch.py
```

Device acceptance checks:

1. Launch the app once, then add both sizes of **MeloX → Music Player** to the Home Screen.
2. Start a playlist, pause partway through a song, and note its queue index and time.
3. On the Home Screen, resume and pause. Verify that the app never opens and that
   both controls and the app agree on the song and time.
4. Terminate the paused app from the app switcher. Resume from the widget and
   verify the same song, time and subsequent shuffle order.
5. Tap Next while paused. Verify the next track starts, then tap its artwork to
   open Now Playing without changing the queue or restarting the song.
6. In the medium widget, test Previous while paused and after terminating the app.
   Verify the original shuffle/repeat order and the app's restart preference are respected.
7. Like and unlike the displayed song in each size. Verify that solid red and white
   outline hearts switch together, and the app and account agree. Repeat
   after terminating the app while paused; it must not start playback.
8. Check a signed-out account, an empty queue, a queue's final track, unavailable
   network/audio, long titles, and tinted Home Screen appearance.

Interactive widgets require an actual device or a booted iOS runtime. A successful
SDK build and standalone checks do not establish that all device cases passed.

## Device preview

The following screenshot was provided by the tester after confirming the widgets
on an iPhone 15 with development build 9110603. The medium widget is shown above
the small widget.

![Medium and small playback widgets on iPhone](screenshots/ios/playback-widgets.jpg)
