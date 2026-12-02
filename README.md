# vanta-management

The boss menu for jobs and gangs in [Vanta Core](https://github.com/Vanta-Core-FiveM/vanta-core). Forked from qb-management.

- **Employees:** everyone in your job or gang, online and offline (from the players table), with their grade.
  Promote, demote or fire anyone below your own grade. Offline characters are changed in the database.
- **Hiring:** offer a place to someone standing next to you. They press `Y` to accept (or let it run out).
  With `Config.RequireConsent = false` they are hired on the spot, as in qb-management.
- **Business money:** the menu shows your job's or gang's account balance from
  [vanta-banking](https://github.com/Vanta-Core-FiveM/vanta-banking). Deposits, withdrawals and who else may use
  the account are done at a bank branch, where the boss manages it.
- **Boss stash** (`boss_<job>`, the same stash qb-management used) and the **outfit wardrobe** (vanta-clothing).
- Several boss-menu spots per job or gang, with vanta-target or `[E]` prompts.

The menu is a Vanta UI page (no qb-menu, qb-input or PolyZone).

## Requirements

- [vanta-core](https://github.com/Vanta-Core-FiveM/vanta-core) and [oxmysql](https://github.com/overextended/oxmysql)
- [vanta-inventory](https://github.com/Vanta-Core-FiveM/vanta-inventory), for the boss stash

### Optional

- [vanta-banking](https://github.com/Vanta-Core-FiveM/vanta-banking): the business balance and the money exports
- [vanta-target](https://github.com/Vanta-Core-FiveM/vanta-target): target options at the boss menus. Without it,
  or with `setr UseTarget false`, they use `[E]` prompts
- [vanta-clothing](https://github.com/Vanta-Core-FiveM/vanta-clothing): the wardrobe button

## Installation

Put this folder in your `resources` directory and add, after `vanta-core` (and vanta-banking if you use it):

```cfg
ensure vanta-management
```

It also answers to the `qb-management` name. Settings are in `config.lua`: the boss-menu spots for each job and
gang (the gang spots are placeholders at the map's centre and are skipped until you set them), distances,
duty, hiring offers and the stash size.

### For other resources

Open the menu (client): `TriggerEvent('qb-bossmenu:client:OpenMenu')`, `TriggerEvent('qb-gangmenu:client:OpenMenu')`
or `TriggerEvent('vanta-management:client:OpenMenu', 'job' | 'gang')`. The server only accepts it at a spot listed
in `Config.BossMenus` / `Config.GangMenus`, so add your spot there.

Add entries to the menu (client, qb-menu style: `header`, `txt`, `params = { event, isServer, args }`):

```lua
local id = exports['vanta-management']:AddBossMenuItem({ header = 'Order vehicles', params = { event = 'my-job:client:Order' } })
exports['vanta-management']:RemoveBossMenuItem(id)
-- AddGangMenuItem / RemoveGangMenuItem for gangs
```

The old society-money exports pass through to vanta-banking (server side):

```lua
exports['vanta-management']:GetAccount('mechanic')            -- balance (GetGangAccount for gangs)
exports['vanta-management']:AddMoney('mechanic', 500, reason)  -- AddGangMoney
exports['vanta-management']:RemoveMoney('mechanic', 500, reason) -- RemoveGangMoney; false if it can't cover it
```

New code should call vanta-banking directly.

## Security

The server decides everything. The page only asks, and every action checks:

- you are the boss of **your own** job or gang (from vanta-core's grade list), on duty for jobs, and standing at
  one of its boss-menu spots;
- the person you change is in your job or gang and below your grade, and isn't you;
- the new grade exists and isn't above your own;
- the person you hire is next to you and not already a member, and accepts (or is hired straight away with
  consent off);
- one action per second per player.

Offline characters are changed with one parameterised `UPDATE` that only applies if their row still holds what was
read and they haven't logged in meanwhile, so it can't overwrite a newer change or their money and items.

### Changes from qb-management

- **The employee list was an SQL injection:** the job or gang name came from the client and was pasted into
  `LIKE '%...%'`. Any boss could read other jobs' staff or run their own SQL. The name is now the caller's own job,
  passed as a parameter, and matched exactly (`lost` no longer matches `lostmc`).
- **A boss could take over any character:** the grade event set any citizen id to the boss's job at any grade up to
  the boss's, whatever job they had, online or offline. Now the target must already be in your job or gang.
- **A boss could fire anyone on the server:** firing only compared grade numbers across different jobs, so a
  grade-4 mechanic boss could fire the police chief. Now the target must be in your job or gang and below you.
- **Bosses could demote or fire their equals and superiors**, and promote to grades that don't exist. Fixed.
- **Hiring took any player id from anywhere** with no consent: a boss could pull a police officer out of their job
  from across the map, or "re-hire" a colleague (even a superior) back to grade 0. Now the player must be next to
  you, not already a member, and accept.
- **Nothing but the stash checked where you were:** every action worked from anywhere by triggering the event.
  Now all of them need you at a boss-menu spot (and on duty for jobs).
- The nearby-players list (with citizen ids) answered any client; it now needs a boss at the menu.
- The promotion message shown to the employee was text sent by the boss's client; it now comes from the server.
- Offline changes loaded the whole character and saved it back, which could overwrite a player who logged in
  meanwhile.
- A boss demoted while their menu was open got a **permanent ban** on their next click (`ExploitBan`). Refused
  requests are now just refused.
- Replaced qb-menu and the hard-coded English notifications with the Vanta UI and locales. qb-input was listed
  as a dependency but never used. The gang menu's broken event names (`qb-gangmenu:lient:ManageMember`, `Warbobe`) are gone.

## Testing

```sh
lua tools/test_server.lua
```

Runs the real server files against fake natives, a fake Vanta Core and a fake players table (127 checks: the
SQL injection, taking over or firing other jobs' members, grade limits, distance and duty, hiring offers, offline
edits and races, gangs, the stash, the qb event names and the money exports).

## Credits

Based on qb-management by Kakarot and the QBCore Framework team; their history is kept in this repository's git log.

## License

GPL-3.0, like qb-management (see LICENSE).
