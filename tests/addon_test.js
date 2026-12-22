// Runs Core.lua next to WoW AI's real Map.lua in a Lua VM. Map.lua is read from the installed
// addon; set WOWAI_DIR to use another copy. OpenMap and the client are stubs (stub.lua).
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const luaparse = require('luaparse');
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');

const WOWAI = process.env.WOWAI_DIR || 'C:/Program Files (x86)/World of Warcraft/_forever_/Interface/AddOns/WoWAI';
const read = (...p) => fs.readFileSync(path.join(...p), 'utf8').replace(/^\uFEFF/, '');
const CORE = read(__dirname, '..', 'WoWAI_OpenMap', 'Core.lua');
const MAP = read(WOWAI, 'Map.lua');

const ROUTE = `{ epoch = "e", version = 1, layers = { { name = "walk", title = "Walk", ordered = true, loop = false, points = {
  { 1432, 50, 50, "Thelsamar", "poi" }, { 1426, 50, 50, "Kharanos", "npc" }, { 1432, 20, 20, "Back", "quest" } } } } }`;

// before: Lua run after WoW AI loads and before ours does.
function start({ before = '', map = MAP, open = true } = {}) {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  const run = (code, name = 'WoWAI') => {
    if (lauxlib.luaL_loadstring(L, to_luastring(code)) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
    lua.lua_pushstring(L, to_luastring(name));
    if (lua.lua_pcall(L, 1, 0, 0) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
  };
  const get = (expr) => {
    run(`RESULT = tostring(${expr})`);
    lua.lua_getglobal(L, to_luastring('RESULT'));
    const s = to_jsstring(lua.lua_tostring(L, -1));
    lua.lua_pop(L, 1);
    return s;
  };
  run(read(__dirname, 'stub.lua'));
  run(map);
  run('STUB.Fire("ADDON_LOADED", "WoWAI")');
  if (before) run(before);
  run(CORE, 'WoWAI_OpenMap');
  run('STUB.Fire("PLAYER_LOGIN")');
  run(`WoWAIMap.Sync(${ROUTE})`);
  if (open) run('WorldMapFrame:Show()');
  return { run, get };
}
const ours = (vm) => vm.get('Pins(2)');
const noErrors = (vm) => assert.equal(vm.get('table.concat(STUB.errors, "|")'), '');

test('Core.lua is valid Lua 5.1, the game\'s version', () => {
  luaparse.parse(CORE, { luaVersion: '5.1' });
});

test('a route across zones is drawn whole, above OpenMap\'s art, and WoW AI\'s own is hidden', () => {
  const vm = start();
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
  assert.equal(vm.get('Lines(2)'), '2');
  assert.equal(vm.get('Overlay(1).shown'), 'false');
  assert.equal(vm.get('Overlay(2).level'), '2085');
  noErrors(vm);
});

test('a loop closes', () => {
  const vm = start();
  vm.run('WoWAIMapDB.map.layers[1].loop = true; WoWAIMap.Refresh()');
  assert.equal(vm.get('Lines(2)'), '3');
});

test('the map underneath changing (WoW AI\'s own hook) moves the pins and leaves its overlay hidden', () => {
  const vm = start();
  vm.run('STUB.map = 1426; WorldMapFrame:OnMapChanged()');
  assert.equal(ours(vm), '1500,350,1 500,350,2 1200,140,3');
  assert.equal(vm.get('Overlay(1).shown'), 'false');
});

test('zooming redraws the pins at the same screen size', () => {
  const vm = start();
  vm.run('STUB.scale = 4; Overlay(2).scripts.OnUpdate(Overlay(2), 0.2)');
  assert.equal(vm.get('Overlay(2).children[1].scale'), '0.25');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
});

test('OpenMap switching the map underneath leaves no frame with pins at the last map\'s scale', () => {
  const vm = start();
  // As OpenMap's Switch does, all in one frame: the new map first, then its scale. No OnUpdate runs.
  vm.run('STUB.map = 1426; WorldMapFrame:OnMapChanged(); STUB.scale = 8; WorldMapFrame:OnCanvasScaleChanged()');
  assert.equal(vm.get('Overlay(2).children[1].scale'), '0.125');
  assert.equal(vm.get('Overlay(2).regions[1].thickness'), '0.3125');
  assert.equal(ours(vm), '1500,350,1 500,350,2 1200,140,3');
  noErrors(vm);
});

test('a route arriving while the map is open, hide and show, and a pin click', () => {
  const vm = start();
  vm.run('SlashCmdList.WOWAIMAP("hide walk")');
  assert.equal(ours(vm), '');
  vm.run('SlashCmdList.WOWAIMAP("show walk")');
  assert.notEqual(ours(vm), '');
  vm.run('local b = Overlay(2).children[2]; b.scripts.OnEnter(b); b.scripts.OnClick(b)');
  assert.equal(vm.get('WoWAIMapDB.nav.index'), '2');
  assert.equal(vm.get('Overlay(2).children[2].level - Overlay(2).level'), '20'); // the current stop on top
  vm.run(`local m = ${ROUTE}; m.version = 2; m.layers[1].points[3] = nil; WoWAIMap.Sync(m)`);
  assert.equal(ours(vm), '500,350,1 -500,350,2');
  noErrors(vm);
});

test('on Blizzard\'s map WoW AI draws by itself, and ours comes back with OpenMap\'s', () => {
  const vm = start();
  vm.run('OM.stitched = false; OM.cb.OpenMap_StitchedChanged("OpenMap_StitchedChanged", false)');
  assert.equal(ours(vm), '');
  assert.equal(vm.get('Pins(1)'), '500,350,1 200,140,3');
  vm.run('OM.stitched = true; OM.cb.OpenMap_StitchedChanged("OpenMap_StitchedChanged", true)');
  assert.equal(vm.get('Pins(1)'), '');
  assert.equal(ours(vm), '500,350,1 -500,350,2 200,140,3');
});

test('opened in combat: no frame level is touched until it ends', () => {
  const vm = start({ open: false });
  vm.run('STUB.combat = true');
  // (WoW AI 0.6.0 sets its pins\' levels in combat itself; only ours are judged here)
  vm.run('local m = getmetatable(WorldMapFrame).__index; local set = m.SetFrameLevel; m.SetFrameLevel = function(self, l) if STUB.combat and self.parent == Overlay(1) then return end return set(self, l) end');
  vm.run('WorldMapFrame:Show()');
  noErrors(vm);
  assert.notEqual(vm.get('Overlay(2).level'), '2085');
  vm.run('STUB.combat = false; STUB.Fire("PLAYER_REGEN_ENABLED"); STUB.RunTimers()');
  assert.equal(vm.get('Overlay(2).level'), '2085');
  noErrors(vm);
});

test('steps aside for a WoW AI that raises itself above OpenMap\'s art', () => {
  const raising = MAP.replace('function M.Refresh()', 'function M.Refresh()\n\tif overlay and OpenMapAPI then overlay:SetFrameLevel(OpenMapAPI.ArtTopLevel() + 2) end');
  assert.notEqual(raising, MAP);
  const vm = start({ map: raising });
  assert.equal(vm.get('Overlay(1).shown'), 'true');
  assert.equal(vm.get('Overlay(2) == nil'), 'true');
  noErrors(vm);
});

test('a changed WoW AI or OpenMap: said, and nothing replaced', () => {
  for (const before of ['OpenMapAPI.major = 2', 'OpenMapAPI.WorldFromMap = nil', 'WoWAIMap.Navigate = nil']) {
    const vm = start({ before: `${before}; WAS = WoWAIMap.Refresh`, open: false });
    assert.equal(vm.get('WoWAIMap.Refresh == WAS'), 'true');
    assert.match(vm.get('table.concat(STUB.prints, "|")'), /not active/);
  }
});

test('an error while drawing is reported once and gives the map back to WoW AI', () => {
  const vm = start({ before: 'WAS = WoWAIMap.Refresh', open: false });
  vm.run('OpenMapAPI.WorldFromMap = function() error("boom") end; WorldMapFrame:Show(); WorldMapFrame:OnMapChanged()');
  assert.equal(vm.get('#STUB.errors'), '1');
  assert.equal(vm.get('WoWAIMap.Refresh == WAS'), 'true');
  assert.equal(vm.get('Overlay(1).shown'), 'true');
});

test('/aiopenmap says how things are, on and off', () => {
  const vm = start();
  vm.run('SlashCmdList.WOWAIOPENMAP("")');
  assert.match(vm.get('STUB.prints[#STUB.prints]'), /3 pin\(s\), 2 line\(s\)\. Levels: art 2083, ours 2085, WoW AI's 2000/);
});
