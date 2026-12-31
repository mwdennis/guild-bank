# Guild Bank Sync

Keeps the guild website's bank page in step with the in-game guild bank, for WoW: Forever. Only officers need this. Members just use the website ([mwdennis/guild-sync](https://github.com/mwdennis/guild-sync)).

There are two parts, because the game doesn't let addons contact websites:

- **The addon** (`GuildBankSync/`) reads the bank, helps you deliver requests, and records what you take out, mail and trade.
- **The Windows app** (`app/`) sends what the addon recorded to the website, and brings requests back to the addon.

## Install

1. Unzip `GuildBankSync-addon.zip` into `World of Warcraft\_forever_\Interface\AddOns`, so you have `AddOns\GuildBankSync\GuildBankSync.toc`. Restart the game if it's running.
2. Run `GuildBankSync-Setup.exe`. It isn't signed, so Windows may warn you: choose **More info → Run anyway**. It installs for your Windows account only and doesn't need administrator rights.
3. In the app, check the World of Warcraft folder. Press **Get code**, copy the code from the website's Officers page, and press **Connect**.

Closing the app's window leaves it running next to the clock.

**Updating:** run the new `GuildBankSync-Setup.exe` over the old version. Your settings are kept.

**If you used a version without an installer** (0.1.2 or older): install this one, then delete your old `GuildBankSync.exe`. It stays connected.

**Uninstalling:** remove Guild Bank Sync in Windows under **Settings → Apps**. That also deletes the app's settings, so you'd need a new code to connect again. To remove the addon, delete its folder from `AddOns`.

## Use

The game only saves and loads addon data on **/reload** and at login or logout, so that's when things sync. The addon window's **Sync now** button does a reload for you.

**Keeping the bank list current:** open the guild bank, wait for "Bank saved", then reload.

**Delivering a request:**

1. Claim it from the Discord message or the website, then reload.
2. At the guild bank, press **Take from bank**. It takes exactly what's needed, splitting stacks if necessary.
3. At a mailbox, press **Fill mail** and check it, then press Send. Or open a trade with the member, press **Fill trade**, and accept as usual.
4. Press **OK** when the addon offers to reload. The website then marks the request as delivered. With more to deliver, choose **Later** and reload once at the end.

You can also move everything by hand; the addon still notices. The minimap button or `/gbs` opens the window at any time. `/gbs minimap` hides or shows the button.

If you hand items to a member's alt, the addon records it but can't tell it was for the request. Use **Mark delivered** on the website.

## What is recorded

Only guild bank contents, the game's own bank log, and bank items you withdraw, deposit, mail or trade. Your own items, mail and trades are never recorded, and neither are other guilds' banks.

The app reads the addon's saved file and writes the addon's `Inbox.lua`. It doesn't touch the running game.

## Development

- Addon tests, which run the addon in a small simulation of the game: `lua5.1 spec/addon_spec.lua`
- Lint: `luacheck .`
- Windows app: `dotnet build app -c Release`, or `./app/build-installer.ps1` for the installer too
- Release: on GitHub, go to **Releases → Draft a new release**, create a new tag such as `v0.1.0` on `main`, and publish. GitHub builds both downloads and attaches them a few minutes later.
