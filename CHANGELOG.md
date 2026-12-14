# Changelog

## 1.0.16

2026-12-14

- Who paid an enemy back, and how often: the card of an enemy names every player of the clan who killed him, each with his own count, the busiest first, with you among them: "Paid back by the clan 6 times: Grom 3, you 2, Zul 1". Every member keeps his own count and tells it with his list, so the numbers are right whoever was in the game when the kill was made.
- The Clan tab shows beside every member how often he paid somebody back, all in all.
- The counts need this version on both sides. A member with an older one is counted for his own enemies, and for the rest only by what you heard while in the game; once he updates, everything he did is told.

## 1.0.15

2026-12-14

- Updating with a double click: the file Update-GayList.bat (on the release page, Windows) fetches the newest version and puts it in place of the old one. It finds the game by itself; kept in `Interface\AddOns` it also installs the addon from nothing. After it, `/reload` in the game is enough.
- The addon says when a newer version is out: clanmates tell each other which version they run, and who has an older one gets one line in the chat at login and a note in the corner of the window, until he updates. An addon cannot download anything by itself: the game gives addons no internet.

## 1.0.14

2026-12-14

- An enemy who came with a friend's list, when that friend is in your clan now and has him: the card said the friend's name twice ("from the list of your friend X" and "Listed by: X"). Such an enemy is the clan's now, everywhere: the card, the words under his name on the list, the alert. The friend's old note is not shown beside the clan's.

## 1.0.13

2026-12-14

- A name is no longer said twice beside an enemy who came from the clan or from a friend. The chip after his name says whose enemy he is, so the note under it stands alone, without "X says:", and the line that tells how he got on the list no longer repeats the name. The same on the player's card and in the alert. When several clanmates have him, the note still says who wrote it.
- "Long range" no longer promises 60 yards. The game takes that number, but draws the nameplate of a player who is not your target no farther than 40 to 45 yards. The line at the bottom of the window now reads "long range" without a number, and the option says what it really gives.
- Four lines of the settings that were cut short with dots can be read in full.
- /gay shots also takes the card of a player and the settings from top to bottom.

## 1.0.12

2026-12-14

- A clan knows players who play more than one character. Another character of yours comes into your clan by itself: log in with it, and as soon as somebody of the clan is in the game it is a member, with nothing to type and nobody to ask.
- The "Clan" tab shows a player once, under the name of his first character, with his other characters after it and the one he is in the game with. The news, the "is in the game" line and the payback notice name the character and the player.
- Leaving the clan, putting a player out and hiding a player's enemies now go for the player: all his characters at once. The one who leads does so with any character of his.
- An enemy who came with a friend's list is no longer marked twice when that friend is now in your clan: one chip, the clan's. The "Friends" tab says that his enemies come by themselves now.
- /gay shots walks through the tabs of the window and takes the game's own screenshot of each, for reports.
- Members with an older version stay in the clan as before; they see every character as a member of its own until they update.

## 1.0.11

2026-12-14

- Clans work on the realms where the game reports that addon chat is restricted. The addon took that report for "no messages at all" and would not call anybody into a clan or ask to be let into one, although the hidden whispers a clan talks with pass there as everywhere. It no longer asks ahead: it sends, and goes by what the game answers.
- When the game does not take a message, the "Clan" tab says so at once, with the game's answer in it, instead of waiting for a reply that cannot come.

## 1.0.10

2026-12-14

- Whose enemy a player is shows right after his name on the list: a blue chip with the name of the clanmate who has him (and how many more of the clan do), a lilac chip with the name of the friend whose list he came with.
- A new enemy of a clan member is on the lists of the others at once: the change itself is sent to everybody who is in the game, nobody has to ask for it. If he stands next to you, the alert comes at the next look around. Changes and removals travel the same way. Members with an older version keep getting everything as before.
- The news of the clan show who listed whom.
- The flag over an enemy's nameplate floats smoothly: it moved in small jerks.

## 1.0.9

2026-12-14

Joining a clan: by its code or by the name of a member.

- Every clan has a code. A member opens it with the "Clan code" button and sends it anywhere: a chat, Discord, Telegram. Whoever pastes it into the "Clan" tab joins without a question, as soon as any member of the clan is in the game.
- Without a code, type the name of anybody who is in the clan: that member gets a question and decides. The game's right-click menu of a player has the line "Ask to join his clan".
- A request waits: it is kept and asked again by itself until somebody of the clan is in the game. It can be taken back.
- The one who leads the clan can make a new code. The old codes then no longer let in by themselves.

## 1.0.8

2026-12-14

- The "Clan" filter of the list shows every enemy of the clan, your own included. Before, your own entries were left out of it, so in a clan of one the filter was empty although the clan did have your list.
- The box next to the filter has a new line "Mine": what the clan has from you.

## 1.0.7

2026-12-13

Clans: one shared list for you and your friends.

- New tab "Clan". Make a clan inside the addon (it has nothing to do with the guilds of the game) and call players into it. Everyone who is called gets a question and decides.
- The enemies of every member show up on the list of all the others, with whose enemy it is and that member's note. New entries and changes travel by themselves while members are in the game together.
- When a member kills an enemy of yours, a notice with a sound tells you who paid back for you. The news of the clan are kept in its tab.
- The list has filters: everybody, your own, the clan's, your friends'; one member or one friend; near right now, paid back or not, with a note, never met.
- New settings: how loud the alert is for your own enemies, for the clan's and for your friends' (banner and sound, banner without sound, a chat line, nothing), a sound of its own for each kind, and switches for the news of the clan.
- The friends of the game can be picked for a name box with one click. The game's right-click menu of a player has Gay List lines: send my list, ask for a list, call into the clan, add to the enemies.
- Killing a player from a friend's list no longer turns him into your own entry.

## 1.0.6

2026-12-13

- The addon keeps a short record of how it noticed each enemy player (nameplate, click, mouseover) and from how far. It stays in the addon's saved file on your computer and is sent nowhere; it is there to find out why somebody was not noticed.

## 1.0.5

2026-12-13

The addon notices listed players in more ways, and from farther away.

- Every nameplate the game shows is read, together with the target of your target and whatever your party or raid has in target.
- New setting "Long range": nameplates are asked to show as far as the game allows, because the addon sees exactly as far as a nameplate is drawn. Switching it off puts the old distance back.
- New setting "Enemy nameplates": they are switched on at login when they are off. Hide them later with your key and the addon only tells you what that costs.
- The window shows the nameplate range the game is using.

## 1.0.4

2026-12-13

Fix for non-Russian game clients.

- Russian (Cyrillic) names are no longer drawn as empty boxes on English and other non-Russian clients.
- The addon now uses the game's own font for every alphabet, the same way the game's own windows do.

## 1.0.3

2026-12-13

Fixes after a full check of the addon.

- The killer is found more reliably: a fresh death recap is no longer taken for an old one.
- A note being typed after a death stays when you die again.
- Names typed by hand are checked: digits and symbols are not a name.
- A player from a friend's list who kills you, or whom you add yourself, becomes your own entry.
- A note made of spaces only is not saved.

## 1.0.2

2026-12-13

First public release.

- Kill list that fills itself: the killer and the whole gang
- Rainbow alert with a sound when a listed player is nearby
- Notes, revenge counter, nameplate marks
- List sharing in the game and by text code
- Russian and English
