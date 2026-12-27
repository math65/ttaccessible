## v1.13.0-beta.8 (build 64) — 2026-12-27

### VoiceOver and announcements

- **Rotor actions now apply to the person or channel under the VoiceOver cursor.** If the keyboard selection was on someone else, you could mute or move the wrong person. Press VO-Shift-M to open the current row’s menu, or Shift-F10 for the keyboard selection.
- **Silence channel messages while you use another app.** In Preferences > Announcements, turn off “Use the same mode for all event types” and choose “No announcement” for Channel messages. You can still hear private messages and keep your foreground VoiceOver settings.

### Microphone

- **Channels can set your microphone level.** VoiceOver reads “Set by the channel” after the percentage. Your own setting returns when you leave for a channel without a fixed level.
- **Reduce distortion when you speak loudly.** Select “Limit loud peaks from the microphone” in Preferences > Audio. It’s off by default and always on when the channel sets the level.
- **Microphone audio keeps its timing** when your device and the channel use different sample rates. Please tell us how your voice sounds, especially with a 44.1 kHz microphone in a 48 kHz channel.

### Servers and streaming

- **Export your servers as a web page.** Choose Server > Export Server List > Web page of links. Each link opens in a TeamTalk client and includes any saved passwords. Links now preserve special characters in passwords and channel names.
- **Find out right away if a channel blocks streaming.** The app checks your permission before looking up a web page.
- **Fixed a cause of crashes when quitting** after using TeamTalk.

Thanks to Rocco Fiorentino, Johann Tan and mingviolin1997-ar for their contributions.

### Download
[ttaccessible-1.13.0-beta.8-64.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.8/ttaccessible-1.13.0-beta.8-64.zip)

## v1.13.0-beta.7 (build 63) — 2026-12-14

### Streaming and audio

- **Stream audio from a YouTube link.** Press Option-Command-U and paste the address of the page. tt-Accessible finds the media and streams it to your channel. This also works with other sites supported by yt-dlp, now built into the app.
- **Pick which inputs to stream.** In the source list, press Right Arrow to expand your audio interface, then select an individual input or a stereo pair.
- **Choose where you hear TeamTalk.** If your interface has several outputs, you can send tt-Accessible to outputs 3 and 4, for example.
- **Mixer adjustments stop when you release the arrow key.** Holding the key down could leave the volume rising or falling after you let go.
- **Guest volume and pan are remembered by nickname.** Guests with the same nickname share these settings.
- **Echo cancellation works again in mono channels** when you listen through stereo speakers.

### VoiceOver and languages

- **Review your whole message before sending it.** VoiceOver could stop reading after a few characters in both channel and private messages.
- **The first time you stream audio from an app,** a macOS permission prompt could silence your Mac, including VoiceOver. This beta includes a fix we'd like you to try.
- **tt-Accessible is now available in Russian** thanks to Georgy Aliabyev.

### Channels

- **Channel operators can give someone the floor or take it away.** Select a user and choose User > Transmit Control. You can also manage permission to send channel messages, transmit video, share a screen and stream media files.
- **Push-to-talk tells you when you don't have permission to speak** in the current channel.
- **Sort channels by creation order** in Preferences > Connection. The order follows the channel numbers assigned by the server. If the server reuses a deleted channel's number, a new channel may appear earlier in the list.
- **You now join the initial channel assigned to your account** when you connect, even if it's hidden.

### TLS certificates

- **You can verify a server's certificate on encrypted connections.** Select the server, press Command-E, import the certificate authority's PEM file and select “Verify the server certificate”. This checks the certificate chain. It does not check the server name.
- **.tt files preserve certificate verification settings.** If the server requires a client certificate, its private key is stored in your keychain. You choose whether to include it when exporting. If included, the key is written to the file in plain text.

Thanks to Rocco Fiorentino for his contributions and to Ron J. for reporting the certificate issue.

### Download
[ttaccessible-1.13.0-beta.7-63.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.7/ttaccessible-1.13.0-beta.7-63.zip)

## v1.13.0-beta.6 (build 62) — 2026-10-18

One fix, for file transfers.

### Files
- **Uploading and downloading files is much faster.** Transfers were capped at around 500 kB/s whatever your connection, and the further away the server, the lower the cap. The server had nothing to do with it. On my server, a 740 MB file now goes up at 30 MB/s and comes down at 20 MB/s. How much faster it gets for you depends on your connection and on the server's.

### Download
[ttaccessible-1.13.0-beta.6-62.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.6/ttaccessible-1.13.0-beta.6-62.zip)

## v1.13.0-beta.5 (build 61) — 2026-10-11

Two small fixes, both found by Ron.

### Channels
- **The audio codec settings are dimmed when someone is in the channel.** A server refuses to change a channel's codec while anyone is in it, you included, and the bitrate is part of the codec. Before, you only found out after clicking OK, with "Channel has active users". Now the Audio Codec settings are dimmed as soon as the dialog opens, and a line under the heading says why. The official TeamTalk app does the same. To change the codec, wait until the channel is empty.

### macOS 12 Monterey
- **About tt-Accessible should now appear at the top of the app menu.** It was the last item macOS 12 still left out. I could only check it on a newer macOS, so if you're on Monterey, please tell me whether it's there.

### Download
[ttaccessible-1.13.0-beta.5-61.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.5/ttaccessible-1.13.0-beta.5-61.zip)

## v1.13.0-beta.4 (build 60) — 2026-10-08

This beta adds Transmit Control: if you run a channel, you can now decide who may speak, write or stream in it, as in the official TeamTalk app.

### Deciding who may speak
- **Give or take the floor.** Select someone in the channel tree, then choose User > Transmit Control, or use the context menu on that person. You can allow or block channel messages, voice, video, desktop sharing and media file streaming, one by one. A checkmark means the person is allowed.
- **The app confirms each change**, for example "Camille can now speak" or "Camille can no longer speak".
- **In an ordinary channel**, everyone may do everything until you remove a checkmark. **In a classroom channel** it's the other way round: nobody may speak until you allow them, operators included. There, the submenu also offers the same five choices for everyone at once; select the channel itself to see only those.
- You need to be an operator of the channel, or have an account allowed to modify channels. Otherwise the command is dimmed in the User menu and absent from the context menu.
- The classroom checkbox in the channel dialog now points you to Transmit Control, instead of sending you to another app.
- The person isn't told when you change what they may do. The official app doesn't tell them either.

Thanks to radio1975 for asking for it.

### Updates
- **New versions show up as soon as the app opens.** The check used to wait until the app had finished starting up, plus a few seconds. You'll notice the difference from the next update onward.

### Download
[ttaccessible-1.13.0-beta.4-60.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.4/ttaccessible-1.13.0-beta.4-60.zip)

## v1.13.0-beta.3 (build 59) — 2026-10-02

This beta is about channels where people speak one at a time, and about server administration. In those channels you could only speak once; you can now speak as many times as your turn comes, and the app tells you where you stand in the queue.

### Speaking one at a time
Some servers have channels where only one person is heard at a time. You open your microphone, the server puts you in a queue, and it gives you the floor when your turn comes.

- **You can speak more than once in these channels.** Before, your first turn worked, then everything you said afterwards went nowhere, without any warning. It happened in every microphone mode, push-to-talk included.
- **The app tells you when it's your turn.** When the floor comes to you, you hear a sound and "It's your turn to speak". When your turn ends, another sound and "Your turn to speak has ended". While you wait, you hear your position: "You are number 3 in the speaking queue". The official TeamTalk app plays the sounds, but doesn't tell you your position.
- You can turn these announcements off in Preferences > Announcements, under "Speaking turn in a queue".

### Creating and editing channels
- **The channel dialog has everything the official app has.** In addition to what was there before, you can now set:
  - a classroom channel, where only listed people may speak;
  - a channel where only operators hear what is said;
  - a hidden channel;
  - an operator password, which makes anyone joining with it an operator;
  - the delay before the next person in the queue gets the floor;
  - time limits for voice and for media.
- **One thing this app can't do yet**: give or take the floor in a classroom channel. The checkbox says so, and you can manage that list from another client.
- **Editing a channel no longer changes its codec.** A channel using Speex, or with no codec at all, was converted to Opus as soon as you saved it. Changing the topic of a channel with people in it also failed, because the server refuses a codec change while the channel is occupied.

### Server administration
- **Editing an account no longer wipes what the form doesn't show.** Saving an account erased its other settings, including the channels where it is made operator automatically. And if saving failed, the account could disappear entirely while the app still announced it as updated.
- **Errors are shown.** When the server refuses to create, edit or delete an account, you now hear why. "Account updated" and "Account deleted" are only announced when it really worked.
- **An account that has never logged in says "Never".** It used to show a date in 1970, which VoiceOver read as a real date.

### Streaming
- **Streams from a device or an app are encoded at a higher quality on your Mac before they go out.** It costs no extra bandwidth. Thanks to Rocco Fiorentino.

### Known
- We haven't yet tested a turn that ends while you're streaming from a device. If something sounds wrong at that moment, please tell us.

### Download
[ttaccessible-1.13.0-beta.3-59.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.3/ttaccessible-1.13.0-beta.3-59.zip)
