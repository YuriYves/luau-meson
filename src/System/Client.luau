--!strict
--!optimize 2
--!native

-- || Yuri || --

--//===---------------------------------===//
--// Remotes
--//===---------------------------------===//

const Reliable	= script.Parent.Parent.Reliable

--//===---------------------------------===//
--// Structure of Arrays
--//===---------------------------------===//

const NAMES		: array<string>				= {}
const IDS		: hash<string>				= {}
const READS		: array<read>				= {}
const SIZES		: array<size_t | false>		= {}
const LISTENERS	: array<array<callback>>	= {}
const DATA		: hash<string, auto>		= {}

local CHANGED	: array<size_t>				= {}
local COUNT		: size_t					= 0

--//===---------------------------------===//
--// Handling
--//===---------------------------------===//

const function DISPATCH(Changed: array<size_t>, Count: size_t): ()
	for Index: size_t = 1, Count do
		const Id	: size_t	= Changed[Index]
		const Value	: auto		= DATA[NAMES[Id]]
		for _, Callback: callback in LISTENERS[Id] do Callback(Value) end
	end
end

Reliable.OnClientEvent:Connect(function(Buffer: buffer): ()
	const Length	: size_t	= buffer.len(Buffer)
	local Offset	: size_t	= 0
	local Count		: size_t	= 0
	
	while Offset < Length do
		const Id	: size_t			= buffer.readu8(Buffer, Offset)
		local Size	: size_t | false	= SIZES[Id]
		
		Offset	+= 1
		
		if not Size then
			local Scale	: size_t	= 1
			Size	= 0
			
			repeat
				const Byte	: size_t	= buffer.readu8(Buffer, Offset)
				Size	+= Byte % 0x80 * Scale
				Scale	*= 0x80
				Offset	+= 1
			until Byte < 0x80
		end
		
		DATA[NAMES[Id]]	= READS[Id](Buffer, Offset, Size)
		Offset			+= Size :: size_t
		
		if LISTENERS[Id] then
			Count			+= 1
			CHANGED[Count]	= Id
		end
	end
	
	if Count > 0 and coroutine.status(task.spawn(DISPATCH, CHANGED, Count)) ~= 'dead' then CHANGED = {} end
end)

--//===---------------------------------===//
--// Interface
--//===---------------------------------===//

export function Template(_: string, Fields: hash<string, datatype>): ()
	if COUNT > 0 then error('Meson: Template can only be called once', 0) end
	
	const Names	: array<string>	= {}
	local Count	: size_t		= 0
	
	for Key: string in Fields do
		Count			+= 1
		Names[Count]	= Key
	end
	
	table.sort(Names)
	
	for _, Key: string in Names do
		const Type		: datatype	= Fields[Key]
		const NetRead	: read?		= Type[7]
		COUNT	+= 1
		NAMES[COUNT], IDS[Key], SIZES[COUNT]	= Key, COUNT, if Type[6] then false else Type[3]
		READS[COUNT]							= if NetRead then function(Buffer: buffer, Offset: size_t, Size: size_t): auto return NetRead(Buffer, Offset, Size, DATA[Key]) end else Type[2]
	end
	
	Reliable:FireServer()
end

export function Get(Key: string): auto
	return DATA[Key]
end

export function Listen(Key: string, Callback: callback): ()
	const Id		: size_t			= IDS[Key]
	const Listeners	: array<callback>?	= LISTENERS[Id]
	
	if Listeners then Listeners[#Listeners + 1] = Callback else LISTENERS[Id] = { Callback } end
	
	const Value		: auto	= DATA[Key]
	
	if Value ~= nil then task.spawn(Callback, Value) end
end

--//===---------------------------------===//
--// Aliases
--//===---------------------------------===//

type auto		= any
type size_t		= number
type callback	= ( auto ) -> ()
type read		= ( buffer, size_t, ...auto ) -> auto
type datatype	= array<auto>

type array<T=size_t>			= { T }
type hash<K=string, V=size_t>	= { [K]: V }
