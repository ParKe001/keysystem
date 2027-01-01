local function mul32(a,b)
  local a1=a%65536
  local a2=(a-a1)/65536
  local b1=b%65536
  local b2=(b-b1)/65536
  local low=a1*b1
  local mid=((a1*b2)%65536 + (a2*b1)%65536)%65536
  return (low+mid*65536)%4294967296
end

local function fnv(s)
  local h=2166136261
  for i=1,#s do
    h=bit32.bxor(h,s:byte(i))
    h=mul32(h,16777619)
  end
  return h
end

local SALT="kS7xQ2mV9pLzR4tB"
local m="AAAAA-BBBBB|premium|0||false|1"

print("sig = " .. string.format("%08x%08x", fnv(SALT..m), fnv(m..SALT)))