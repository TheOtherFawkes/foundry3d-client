// Names and paths of files in Foundry's data folder. Any letters of any language, spaces,
// brackets and so on; only what no Windows or Linux file name can hold, "..", and paths
// from the root are left out. The client's twins: textures.gd is_valid_file, sounds.gd.
const PICTURES = "png|jpe?g|webp";
const SOUNDS = "ogg|mp3|wav";
const CHARS = '[^/\\\\:*?"<>|\\u0000-\\u001f]';
const name = (kinds) => { const re = new RegExp(`^${CHARS}+\\.(${kinds})$`, "i"); return (n) => typeof n === "string" && n.length <= 255 && re.test(n) && !n.includes(".."); };
const path = (kinds) => { const re = new RegExp(`^${CHARS}+(/${CHARS}+)*\\.(${kinds})$`, "i"); return (p) => typeof p === "string" && p.length <= 1000 && re.test(p) && !p.includes(".."); };
module.exports = { isPicture: name(PICTURES), isSound: path(SOUNDS), isFile: name(PICTURES + "|" + SOUNDS) };
