--!strict
--!optimize 2
--!native

-- || Yuri || --

--//===---------------------------------===//
--// Remotes
--//===---------------------------------===//

const Reliable	= script.Parent.Parent.Reliable

--//===---------------------------------===//
--// Services
--//===---------------------------------===//

const RunService		= game:GetService('RunService')
const PlayersService	= game:GetService('Players')
const HttpService		= game:GetService('HttpService')
const DataStoreService	= game:GetService('DataStoreService')

--//===---------------------------------===//
--// Settings
--//===---------------------------------===//

const RATE		: number	= 1 / 20
const AUTOSAVE	: size_t	= 60
const RENEW		: size_t	= 90
const STALE		: size_t	= 300
const LOCKWAIT	: size_t	= 3
const LOCKLIMIT	: size_t	= 15
const RETRIES	: size_t	= 3
const SESSION	: string	= HttpService:GenerateGUID(false)

--//===---------------------------------===//
--// State
--//===---------------------------------===//

const NAMES		: array<string>			= {}
const LABELS	: array<string>			= {}
const IDS		: hash<string>			= {}
const SLOTS		: hash<string>			= {}
const WRITES	: array<write>			= {}
const READS		: array<read>			= {}
const SIZES		: array<size_t | false>	= {}
const MEASURES	: array<measure>		= {}
const DEFAULTS	: array<auto>			= {}
const NETMEASURES	: array<netmeasure>	= {}
const NETWRITES	: array<netwrite>		= {}
const ARRAYS	: array<size_t?>		= {}

local STORE		: DataStore?			= nil
local COUNT		: size_t				= 0
local TOP		: size_t				= 0
local PENDING	: size_t				= 0
local STAMP		: size_t				= 0
local LAST		: size_t				= 0

const PROFILES	: hash<Player, profile>	= {}
const READY		: hash<Player, true>	= {}
const BUSY		: hash<size_t, true>	= {}
const DIRTY		: array<Player>			= {}
const QUEUE		: array<Player>			= {}
const BLANK		: buffer				= buffer.create(0)

local DTOP		: size_t				= 0
local SCRATCH	: buffer				= buffer.create(0x100)
local CAPACITY	: size_t				= 0x100
local SAVING	: size_t				= 0
local CLOSING	: boolean				= false
local ACC		: number				= 0

--//===---------------------------------===//
--// Codec
--//===---------------------------------===//

const function GROW(Used: size_t, End: size_t): ()
	repeat CAPACITY *= 2 until CAPACITY >= End
	const Grown	: buffer	= buffer.create(CAPACITY)
	buffer.copy(Grown, 0, SCRATCH, 0, Used)
	SCRATCH		= Grown
end

const function VARINT(Offset: size_t, Value: size_t): size_t
	while Value >= 0x80 do
		buffer.writeu8(SCRATCH, Offset, Value % 0x80 + 0x80)
		Value	//= 0x80
		Offset	+= 1
	end
	buffer.writeu8(SCRATCH, Offset, Value)
	return Offset + 1
end

const function CUT(Length: size_t): buffer
	const Data	: buffer	= buffer.create(Length)
	buffer.copy(Data, 0, SCRATCH, 0, Length)
	return Data
end

const function APPEND(Player: Player, Profile: profile, Id: size_t): ()
	const Top	: size_t	= Profile[TOP] + 1
	Profile[TOP], Profile[TOP + Top]	= Top, Id
	if Top == 1 then
		DTOP		+= 1
		DIRTY[DTOP]	= Player
	end
end

const function MARK(Player: Player, Profile: profile, Id: size_t, Index: size_t): ()
	const Marks	: marks			= Profile[ARRAYS[Id] :: size_t]
	const Stamp	: array<size_t>	= Marks.Stamp

	if not Profile[Id] then
		Profile[Id]	= 1
		APPEND(Player, Profile, Id)
	end

	if Stamp[Index] ~= Marks.Gen then
		const Count	: size_t	= Marks.Count + 1
		Stamp[Index], Marks.Count, Marks[Count]	= Marks.Gen, Count, Index
	end
end

const function SNAPSHOT(Player: Player, Profile: profile): ()
	for Id: size_t = 1, COUNT do
		const Flag	: auto	= Profile[Id]
		Profile[Id]	= true
		if not Flag then APPEND(Player, Profile, Id) end
	end
end

const function SERIALIZE(Profile: profile): buffer
	local Offset	: size_t	= 0
	
	for Id: size_t = 1, COUNT do
		const Label	: string	= LABELS[Id]
		const Value	: auto		= Profile[NAMES[Id]]
		const Size	: size_t	= SIZES[Id] or MEASURES[Id](Value)
		const End	: size_t	= Offset + #Label + Size + 5

		if End > CAPACITY then GROW(Offset, End) end

		buffer.writestring(SCRATCH, Offset, Label)
		Offset	= VARINT(Offset + #Label, Size)
		WRITES[Id](SCRATCH, Offset, Value)
		Offset	+= Size
	end
	
	return CUT(Offset)
end

const function DESERIALIZE(Data: buffer, Profile: profile): ()
	const Length	: size_t	= buffer.len(Data)
	local Offset	: size_t	= 0
	
	while Offset < Length do
		const Skip	: size_t	= buffer.readu8(Data, Offset) + 1
		const Id	: size_t?	= SLOTS[buffer.readstring(Data, Offset + 1, Skip)]
		local Size	: size_t	= 0
		local Scale	: size_t	= 1
		
		Offset	+= Skip
		
		repeat
			Offset	+= 1
			const Byte	: size_t	= buffer.readu8(Data, Offset)
			Size	+= Byte % 0x80 * Scale
			Scale	*= 0x80
		until Byte < 0x80
		
		if Id then Profile[NAMES[Id]] = READS[Id](Data, Offset + 1, Size) end
		Offset	+= 1 + Size
	end
end

const function COPY(Value: auto): auto
	if type(Value) ~= 'table' then return Value end
	const Copy	: hash<auto, auto>	= table.clone(Value)
	for Key: auto, Item: auto in Copy do Copy[Key] = COPY(Item) end
	return Copy
end

const function PACK(Profile: profile): size_t
	local Offset	: size_t	= 0
	
	for Slot: size_t = TOP + 1, TOP + Profile[TOP] do
		const Id	: size_t			= Profile[Slot]
		const Value	: auto				= Profile[NAMES[Id]]
		local Size	: size_t | false	= SIZES[Id]
		
		if Size then
			Profile[Id]	= false
			const End	: size_t	= Offset + Size + 1
			if End > CAPACITY then GROW(Offset, End) end
			buffer.writeu8(SCRATCH, Offset, Id)
			WRITES[Id](SCRATCH, Offset + 1, Value)
			Offset	= End
		else
			const Marks		: marks?	= Profile[ARRAYS[Id]]
			const Partial	: boolean	= Profile[Id] == 1 and not (Marks :: marks).Force
			local Count		: size_t?	= nil

			Profile[Id]	= false
			Size, Count	= NETMEASURES[Id](Value, Marks, Partial)

			const End	: size_t	= Offset + Size + 6
			if End > CAPACITY then GROW(Offset, End) end
			buffer.writeu8(SCRATCH, Offset, Id)
			Offset	= VARINT(Offset + 1, Size)
			NETWRITES[Id](SCRATCH, Offset, Value, Marks, Count)
			Offset	+= Size

			if Marks then Marks.Count, Marks.Gen, Marks.Force = 0, Marks.Gen + 1, false end
		end
	end
	
	Profile[TOP]	= 0
	
	return Offset
end

const function DROP(Player: Player, Profile: profile, Error: auto): ()
	const Count	: size_t	= Profile[TOP]
	local Bad	: size_t	= Profile[TOP + Count]
	local Top	: size_t	= 0
	
	for Slot: size_t = TOP + 2, TOP + Count do
		if Profile[Profile[Slot]] then Bad = Profile[Slot - 1] break end
	end
	
	if const Marks: marks? = Profile[ARRAYS[Bad]] then Marks.Count, Marks.Gen, Marks.Force = 0, Marks.Gen + 1, true end
	
	for Slot: size_t = TOP + 1, TOP + Count do
		const Id	: size_t	= Profile[Slot]
		
		if Id == Bad then continue end
		if not Profile[Id] then Profile[Id] = true end
		
		Top					+= 1
		Profile[TOP + Top]	= Id
	end
	
	Profile[TOP]	= Top
	
	warn(`Meson: '{NAMES[Bad]}' of {Player.Name} not replicated: {Error}`)
end

const function FLUSH(): ()
	for Index: size_t = 1, DTOP do
		const Player: Player	= DIRTY[Index]
		
		if const Profile	: profile?	= PROFILES[Player] then
			local Ok: boolean, Offset: auto	= pcall(PACK, Profile)
			
			while not Ok do
				DROP(Player, Profile, Offset)
				Ok, Offset	= pcall(PACK, Profile)
			end
			
			if READY[Player] then
				Reliable:FireClient(Player, CUT(Offset))
			end
		end
	end

	DTOP	= 0
end

--//===---------------------------------===//
--// DataStore
--//===---------------------------------===//

const function RETRY(Callback: ( ...auto ) -> ...auto, ...: auto): boolean
	for Attempt: size_t = 1, RETRIES do
		if pcall(Callback, ...) then return true end
		if Attempt < RETRIES then task.wait(bit32.lshift(1, Attempt)) end
	end
	return false
end

const function LOAD(Player: Player, Profile: profile): boolean
	const Store		: DataStore		= STORE :: DataStore
	const UserIds	: array<size_t>	= { Player.UserId }
	const Key		: string		= tostring(Player.UserId)
	const Deadline	: number		= os.clock() + LOCKLIMIT
	local Data		: auto			= nil
	local Locked	: boolean		= false
	
	const function Transform(Value: auto, Info: DataStoreKeyInfo?): ( auto, array<size_t>?, hash<string, auto>? )
		const Meta	: hash<string, auto>?	= if Info then Info:GetMetadata() else nil
		Locked	= Meta ~= nil and Meta.S ~= nil and Meta.S ~= SESSION and os.time() - (Meta.T or 0) < STALE and os.clock() < Deadline
		if Locked then return nil end
		Data	= Value
		return Value or BLANK, UserIds, { S = SESSION, T = os.time() }
	end
	
	repeat
		if not RETRY(Store.UpdateAsync, Store, Key, Transform) then return false end
		if not Locked then return Data == nil or (pcall(DESERIALIZE, Data, Profile)) end
		task.wait(LOCKWAIT)
	until not Player.Parent or CLOSING
	
	return false
end

const function ACQUIRE(UserId: size_t): ()
	SAVING	+= 1
	while BUSY[UserId] do task.wait() end
	BUSY[UserId]	= true
end

const function FREE(UserId: size_t): ()
	BUSY[UserId], SAVING	= nil, SAVING - 1
end

const function SAVE(UserId: size_t, Profile: profile?, Release: boolean): ( boolean, boolean )
	const Store		: DataStore		= STORE :: DataStore
	const UserIds	: array<size_t>	= { UserId }
	local Data		: buffer?		= nil
	local Owned		: boolean		= true
	
	if Profile then
		const Ok: boolean, Result: auto	= pcall(SERIALIZE, Profile)
		if Ok then Data = Result else warn(`Meson: data of {UserId} not serialized: {Result}`) end
	end
	
	const Saved	: boolean	= RETRY(Store.UpdateAsync, Store, tostring(UserId), function(Value: auto, Info: DataStoreKeyInfo?): ( auto, array<size_t>?, hash<string, auto>? )
		Owned	= Info ~= nil and Info:GetMetadata().S == SESSION
		if not Owned then return nil end
		return Data or Value, UserIds, if Release then nil else { S = SESSION, T = os.time() }
	end)
	
	return Saved, Owned
end

const function BACKUP(Player: Player, Profile: profile): ()
	const UserId	: size_t	= Player.UserId
	ACQUIRE(UserId)
	
	if PROFILES[Player] == Profile then
		Profile[PENDING], Profile[STAMP]		= false, os.time()
		
		const Saved: boolean, Owned: boolean	= SAVE(UserId, Profile, false)
		
		if not Owned then
			PROFILES[Player]	= nil
			Player:Kick('Meson: session taken by another server')
		elseif not Saved then
			Profile[PENDING]	= true
		end
	end

	FREE(UserId)
end

--//===---------------------------------===//
--// Interface
--//===---------------------------------===//

export function Template(Name: string, Fields: hash<string, datatype>, Defaults: hash<string, auto>?): ()
	if STORE then error('Meson: Template can only be called once', 0) end
	
	const Names		: array<string>	= {}
	local Count		: size_t		= 0
	local Arrays	: size_t		= 0
	
	for Key: string in Fields do
		Count			+= 1
		Names[Count]	= Key
	end
	
	table.sort(Names)
	
	TOP, PENDING, STAMP	= Count + 1, 2 * Count + 2, 2 * Count + 3
	
	for _, Key: string in Names do
		const Type		: datatype	= Fields[Key]
		const Default	: auto		= if Defaults and Defaults[Key] ~= nil then Defaults[Key] else Type[4]
		const Code		: auto		= Type[5]
		
		if Default == nil or type(Code) ~= 'number' or COUNT == 0xFF then error(`Meson: field '{Key}' has no default, no type code or exceeds 255 fields`, 0) end
		
		const Label	: string	= Key .. string.char(Code)
		
		COUNT	+= 1
		NAMES[COUNT], LABELS[COUNT], IDS[Key], SLOTS[Label], DEFAULTS[COUNT]	= Key, string.char(#Key) .. Label, COUNT, COUNT, Default
		WRITES[COUNT], READS[COUNT], SIZES[COUNT], MEASURES[COUNT]				= Type[1], Type[2], if Type[6] then false else Type[3], Type[6]
		
		NETMEASURES[COUNT], NETWRITES[COUNT]									= Type[8] or Type[6], Type[9] or Type[1]

		if Type[8] then
			Arrays			+= 1
			ARRAYS[COUNT]	= STAMP + Arrays
		end
	end

	LAST, STORE	= STAMP + Arrays, DataStoreService:GetDataStore(Name)
end

export function Create(Player: Player): boolean
	if PROFILES[Player] then return true end
	if not STORE then error('Meson: call Template before Create', 0) end
	
	const UserId	: size_t	= Player.UserId
	const Profile	: profile	= table.create(LAST, false)
	
	Profile[TOP], Profile[STAMP]	= 0, os.time()
	
	for Id: size_t = 1, COUNT do Profile[NAMES[Id]] = COPY(DEFAULTS[Id]) end
	for Slot: size_t = STAMP + 1, LAST do Profile[Slot] = { Count = 0, Gen = 1, Stamp = {}, Force = false } end
	
	ACQUIRE(UserId)
	
	if not LOAD(Player, Profile) then
		SAVE(UserId, nil, true)
		FREE(UserId)
		Player:Kick('Meson: data failed to load')
		return false
	end
	
	if not Player.Parent or CLOSING then
		SAVE(UserId, nil, true)
		FREE(UserId)
		return false
	end

	PROFILES[Player]	= Profile
	FREE(UserId)
	if READY[Player] then SNAPSHOT(Player, Profile) end
	return true
end

export function Release(Player: Player): ()
	if const Profile: profile = PROFILES[Player] then
		const UserId	: size_t	= Player.UserId
		PROFILES[Player]	= nil
		ACQUIRE(UserId)
		const Saved: boolean, Owned: boolean	= SAVE(UserId, Profile, true)
		FREE(UserId)
		if not (Saved and Owned) then warn(`Meson: data of {UserId} not saved (lock {if Owned then 'ours' else 'lost'})`) end
	end
end

export function Erase(Target: Player | number): boolean
	const Store		: DataStore	= STORE :: DataStore
	const UserId	: size_t	= if typeof(Target) == 'number' then Target else Target.UserId
	const Player	: Player?	= PlayersService:GetPlayerByUserId(UserId :: any)

	ACQUIRE(UserId)

	if Player then PROFILES[Player] = nil end

	const Erased	: boolean	= RETRY(Store.RemoveAsync, Store, tostring(UserId))

	FREE(UserId)

	if Player then Player:Kick('Meson: data erased') end

	return Erased
end

export function Get(Player: Player, Key: string): auto
	return PROFILES[Player][Key]
end

export function Set(Player: Player, Key: string, Value: auto): ()
	const Profile	: profile	= PROFILES[Player]
	const Id		: size_t	= IDS[Key]
	const Flag		: auto		= Profile[Id]
	Profile[Key], Profile[Id], Profile[PENDING]	= Value, true, true
	if not Flag then APPEND(Player, Profile, Id) end
end

export function Increment(Player: Player, Key: string, Value: size_t): ()
	const Profile	: profile	= PROFILES[Player]
	const Id		: size_t	= IDS[Key]
	const Flag		: auto		= Profile[Id]
	Profile[Key]					+= Value
	Profile[Id], Profile[PENDING]	= true, true
	if not Flag then APPEND(Player, Profile, Id) end
end

export function Push(Player: Player, Key: string, Value: auto): ()
	const Profile	: profile		= PROFILES[Player]
	const Array		: array<auto>	= Profile[Key]
	const Length	: size_t		= #Array + 1
	Array[Length], Profile[PENDING]	= Value, true
	MARK(Player, Profile, IDS[Key], Length)
end

export function Remove(Player: Player, Key: string, Index: size_t): ()
	const Profile	: profile		= PROFILES[Player]
	const Array		: array<auto>	= Profile[Key]
	const Length	: size_t		= #Array
	
	if Array[Index] == nil then error(`Meson: index {Index} is outside '{Key}'`, 2) end
	
	Array[Index]		= Array[Length]
	Array[Length]		= nil
	Profile[PENDING]	= true

	MARK(Player, Profile, IDS[Key], Index)
end

export function SetIndex(Player: Player, Key: string, Index: size_t, Value: auto): ()
	const Profile	: profile		= PROFILES[Player]
	const Array		: array<auto>	= Profile[Key]
	
	if Value == nil or Array[Index] == nil then error(`Meson: index {Index} is outside '{Key}' or value is nil`, 2) end
	
	Array[Index], Profile[PENDING]	= Value, true
	MARK(Player, Profile, IDS[Key], Index)
end

--//===---------------------------------===//
--// Handling
--//===---------------------------------===//

Reliable.OnServerEvent:Connect(function(Player: Player): ()
	if READY[Player] then return end
	READY[Player]	= true
	if const Profile: profile = PROFILES[Player] then SNAPSHOT(Player, Profile) end
end)

PlayersService.PlayerRemoving:Connect(function(Player: Player): ()
	READY[Player]	= nil
end)

game:BindToClose(function(): ()
	CLOSING	= true
	for Player: Player in PROFILES do task.spawn(Release, Player) end
	while SAVING > 0 do task.wait() end
end)

RunService.Heartbeat:Connect(function(Delta: number): ()
	ACC	+= Delta
	
	if ACC > RATE then
		ACC	%= RATE
		FLUSH()
	end
end)

task.spawn(function(): ()
	while not CLOSING do
		const Now	: size_t	= os.time()
		local Count	: size_t	= 0
		
		for Player: Player, Profile: profile in PROFILES do
			if Profile[PENDING] or Now - Profile[STAMP] >= RENEW then
				Count			+= 1
				QUEUE[Count]	= Player
			end
		end
		
		if Count == 0 then
			task.wait(AUTOSAVE)
			continue
		end
		
		const Gap	: number	= AUTOSAVE / Count
		
		for Index: size_t = 1, Count do
			const Player	: Player	= QUEUE[Index]
			QUEUE[Index]	= nil
			
			if CLOSING then continue end
			if const Profile: profile = PROFILES[Player] then task.spawn(BACKUP, Player, Profile) end
			
			task.wait(Gap)
		end
	end
end)

--//===---------------------------------===//
--// Aliases
--//===---------------------------------===//

type auto		= any
type size_t		= number
type profile	= hash<auto, auto>
type datatype	= array<auto>
type write		= ( buffer, size_t, auto ) -> ()
type read		= ( buffer, size_t, ...auto ) -> auto
type measure	= ( auto ) -> size_t
type netmeasure	= ( auto, marks?, boolean ) -> ( size_t, size_t? )
type netwrite	= ( buffer, size_t, auto, marks?, size_t? ) -> ()
type marks		= { [size_t]: size_t, Count: size_t, Gen: size_t, Stamp: array<size_t>, Force: boolean }

type array<T=size_t>			= { T }
type hash<K=string, V=size_t>	= { [K]: V }
