-- Writes a PNG image without compression, in plain Lua.

local Png = {}

local crcTable = {}
for n = 0, 255 do
    local c = n
    for _ = 1, 8 do c = (c & 1) == 1 and (0xEDB88320 ~ (c >> 1)) or (c >> 1) end
    crcTable[n] = c
end

local function crc(c, text, pause)
    for i = 1, #text, 1024 do
        pause()
        for k = i, math.min(i + 1023, #text) do
            c = crcTable[(c ~ text:byte(k)) & 0xFF] ~ (c >> 8)
        end
    end
    return c
end

local function chunk(kind, data, pause)
    local sum = crc(crc(0xFFFFFFFF, kind, pause), data, pause) ~ 0xFFFFFFFF
    return string.pack(">I4", #data) .. kind .. data .. string.pack(">I4", sum)
end

-- rows: one string per row, 4 bytes (red, green, blue, alpha) per pixel.
-- pause() is called often, so the work can be spread over many frames.
function Png.encode(width, height, rows, pause)
    local a, b = 1, 0                         -- Adler-32 checksum of the pixel data
    for y, row in ipairs(rows) do
        rows[y] = "\0" .. row                 -- filter type 0: none
        pause()
        for i = 1, #rows[y] do
            a = a + rows[y]:byte(i)
            b = b + a
        end
        a, b = a % 65521, b % 65521
    end
    local raw = table.concat(rows)
    local parts = { "\x78\x01" }              -- zlib header, then uncompressed blocks
    for i = 1, #raw, 65535 do
        local part = raw:sub(i, i + 65534)
        parts[#parts + 1] = string.pack("<BI2I2", i + 65535 > #raw and 1 or 0, #part, #part ~ 0xFFFF) .. part
    end
    parts[#parts + 1] = string.pack(">I4", b << 16 | a)
    return "\137PNG\r\n\26\n"
        .. chunk("IHDR", string.pack(">I4I4BBBBB", width, height, 8, 6, 0, 0, 0), pause)
        .. chunk("IDAT", table.concat(parts), pause)
        .. chunk("IEND", "", pause)
end

return Png
