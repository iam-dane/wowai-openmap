# WoW AI: OpenMap

A small add-on for World of Warcraft: Forever that shows [WoW AI](https://github.com/chelinho139/wow-ai)'s map routes and pins on [OpenMap](https://github.com/openmap-world/openmap)'s seamless world map. Neither add-on's files are changed.

- Routes and pins appear above OpenMap's map, across zone borders.
- They stay on the map in combat, when OpenMap switches to a map view of its own.
- Hover a pin for its label; click it to navigate there.
- `/aimap` and the navigator arrow work as before.
- When OpenMap is showing Blizzard's own map, WoW AI draws its routes itself.

WoW AI 0.6.1 and later draw on OpenMap's map too, but not in combat. This add-on takes over from it there, so routes stay visible in a fight and pins follow a zoom at once.

## Install

You need WoW AI and OpenMap installed and enabled.

1. Copy the `WoWAI_OpenMap` folder into `World of Warcraft\_forever_\Interface\AddOns`.
2. Fully quit and restart the game.

To remove it, disable or delete the add-on. WoW AI then works as it did before.

## If routes don't show

Open the map, then type `/aiopenmap`. It says whether the add-on is on, what it last drew, and why it is off if it is. It turns itself off if:

- an update to either add-on changes something it needs
- drawing fails with an error (if that happens in combat, only drawing in combat is turned off)

## Not supported yet

- OpenMap's controller view
- Herb and ore spots from the optional `WoWAI_Nodes` add-on

## Development

`npm install`, then `npm test`. The tests run the add-on with WoW AI's real `Map.lua`, read from the default game folder; set `WOWAI_DIR` to a different `WoWAI` folder if yours is elsewhere. OpenMap and the game itself are simulated.

Tested with WoW AI 0.6.0 and 0.6.1. Written against OpenMap v0.8.19.2 (API version 7).

## License and credits

[MIT](LICENSE). The pin colours and the way pins and lines are drawn come from [WoW AI](https://github.com/chelinho139/wow-ai) by chelinho139, also MIT. [OpenMap](https://github.com/openmap-world/openmap) is used through its public interface; none of its code is included.
