--!strict
--!optimize 2
--!native

-- || Yuri || --

--//===---------------------------------===//
--// Services
--//===---------------------------------===//

const RunService	= game:GetService('RunService')

--//===---------------------------------===//
--// Constants
--//===---------------------------------===//

const UNIT: number	= 1 / 0x7FFF

--//===---------------------------------===//
--// Varint
--//===---------------------------------===//

const function VARSIZE(Value: number): number
	return if Value < 0x80 then 1 elseif Value < 0x4000 then 2 elseif Value < 0x200000 then 3 else 4
end

const function VARINT(Buffer: buffer, Offset: number, Value: number): number
	while Value >= 0x80 do
		buffer.writeu8(Buffer, Offset, Value % 0x80 + 0x80)
		Value	//= 0x80
		Offset	+= 1
	end
	buffer.writeu8(Buffer, Offset, Value)
	return Offset + 1
end

--//===---------------------------------===//
--// Types
--//===---------------------------------===//

-- { Write, Read, Size, Default, Code, Measure?, NetRead?, NetMeasure?, NetWrite? }
export type datatype	= { any }

type marks		= { [number]: number, Count: number }

type system		= {
	Template	: ( Name: string, Fields: { [string]: datatype }, Defaults: { [string]: any }? ) -> (),
	Create		: ( Player: Player ) -> boolean,
	Release		: ( Player: Player ) -> (),
	Erase		: ( Target: Player | number ) -> boolean,
	Get			: ( ( Player: Player, Key: string ) -> any ) & ( ( Key: string ) -> any ),
	Set			: ( Player: Player, Key: string, Value: any ) -> (),
	Increment	: ( Player: Player, Key: string, Value: number ) -> (),
	Push		: ( Player: Player, Key: string, Value: any ) -> (),
	Remove		: ( Player: Player, Key: string, Index: number ) -> (),
	SetIndex	: ( Player: Player, Key: string, Index: number, Value: any ) -> (),
	Listen		: ( Key: string, Callback: ( any ) -> () ) -> (),
}

--//===---------------------------------===//
--// Interface
--//===---------------------------------===//

const System: system	= if RunService:IsServer() then require('@self/System/Server') :: system else require('@self/System/Client') :: system

export const Template	= System.Template
export const Create		= System.Create
export const Release	= System.Release
export const Erase		= System.Erase
export const Get		= System.Get
export const Set		= System.Set
export const Increment	= System.Increment
export const Push		= System.Push
export const Remove		= System.Remove
export const SetIndex	= System.SetIndex
export const Listen		= System.Listen

--//===---------------------------------===//
--// Datatypes
--//===---------------------------------===//

export const uint8_t	: datatype	= { buffer.writeu8,	buffer.readu8, 1, 0, 0x01 }
export const uint16_t	: datatype	= { buffer.writeu16, buffer.readu16, 2, 0, 0x02 }
export const uint32_t	: datatype	= { buffer.writeu32, buffer.readu32, 4, 0, 0x03 }
export const int8_t		: datatype	= { buffer.writei8, buffer.readi8, 1, 0, 0x04 }
export const int16_t	: datatype	= { buffer.writei16, buffer.readi16, 2, 0, 0x05 }
export const int32_t	: datatype	= { buffer.writei32, buffer.readi32, 4, 0, 0x06 }
export const float32_t	: datatype	= { buffer.writef32, buffer.readf32, 4, 0, 0x07 }
export const float64_t	: datatype	= { buffer.writef64, buffer.readf64, 8, 0, 0x08 }
export const string_t	: datatype	= { buffer.writestring, buffer.readstring, 0, '', 0x0A, string.len }

export const bool_t		: datatype	= {
	function(Buffer: buffer, Offset: number, Value: boolean): () buffer.writeu8(Buffer, Offset, if Value then 1 else 0) end,
	function(Buffer: buffer, Offset: number): boolean return buffer.readu8(Buffer, Offset) == 1 end,
	1, false, 0x09,
}

export const vector2_t	: datatype	= {
	function(Buffer: buffer, Offset: number, Value: Vector2): ()
		buffer.writef32(Buffer, Offset, Value.X)
		buffer.writef32(Buffer, Offset + 4, Value.Y)
	end,
	function(Buffer: buffer, Offset: number): Vector2
		return Vector2.new(buffer.readf32(Buffer, Offset), buffer.readf32(Buffer, Offset + 4))
	end,
	8, Vector2.zero, 0x0B,
}

export const vector3_t	: datatype	= {
	function(Buffer: buffer, Offset: number, Value: Vector3): ()
		buffer.writef32(Buffer, Offset, Value.X)
		buffer.writef32(Buffer, Offset + 4, Value.Y)
		buffer.writef32(Buffer, Offset + 8, Value.Z)
	end,
	function(Buffer: buffer, Offset: number): Vector3
		return Vector3.new(buffer.readf32(Buffer, Offset), buffer.readf32(Buffer, Offset + 4), buffer.readf32(Buffer, Offset + 8))
	end,
	12, Vector3.zero, 0x0C,
}

export const cframe_t	: datatype	= {
	function(Buffer: buffer, Offset: number, Value: CFrame): ()
		const X: number, Y: number, Z: number, R00: number, R01: number, _, R10: number, R11: number, _, R20: number, R21: number	= Value:GetComponents()
		buffer.writef32(Buffer, Offset, X)
		buffer.writef32(Buffer, Offset + 4, Y)
		buffer.writef32(Buffer, Offset + 8, Z)
		buffer.writei16(Buffer, Offset + 12, math.round(R00 * 0x7FFF))
		buffer.writei16(Buffer, Offset + 14, math.round(R10 * 0x7FFF))
		buffer.writei16(Buffer, Offset + 16, math.round(R20 * 0x7FFF))
		buffer.writei16(Buffer, Offset + 18, math.round(R01 * 0x7FFF))
		buffer.writei16(Buffer, Offset + 20, math.round(R11 * 0x7FFF))
		buffer.writei16(Buffer, Offset + 22, math.round(R21 * 0x7FFF))
	end,
	function(Buffer: buffer, Offset: number): CFrame
		const A: number	= buffer.readi16(Buffer, Offset + 12) * UNIT
		const B: number	= buffer.readi16(Buffer, Offset + 14) * UNIT
		const C: number	= buffer.readi16(Buffer, Offset + 16) * UNIT
		const D: number	= buffer.readi16(Buffer, Offset + 18) * UNIT
		const E: number	= buffer.readi16(Buffer, Offset + 20) * UNIT
		const F: number	= buffer.readi16(Buffer, Offset + 22) * UNIT
		return CFrame.new(
			buffer.readf32(Buffer, Offset), buffer.readf32(Buffer, Offset + 4), buffer.readf32(Buffer, Offset + 8),
			A, D, B * F - C * E,
			B, E, C * D - A * F,
			C, F, A * E - B * D
		)
	end,
	24, CFrame.identity, 0x0D,
}

export function array(Item: datatype): datatype
	const Write	: ( buffer, number, any ) -> ()	= Item[1]
	const Read	: ( buffer, number ) -> any		= Item[2]
	const Size	: number						= Item[3]
	if Item[6] or type(Item[5]) ~= 'number' or Item[5] >= 0x80 then error('Meson: array needs a fixed-size item with a type code below 0x80', 0) end
	return {
		function(Buffer: buffer, Offset: number, Value: { any }): ()
			for Index: number = 1, #Value do
				Write(Buffer, Offset, Value[Index])
				Offset	+= Size
			end
		end,
		function(Buffer: buffer, Offset: number, Length: number): { any }
			const Count	: number	= Length // Size
			const Value	: { any }	= table.create(Count)
			for Index: number = 1, Count do
				Value[Index]	= Read(Buffer, Offset)
				Offset			+= Size
			end
			return Value
		end,
		0, {}, 0x80 + Item[5],
		function(Value: { any }): number return #Value * Size end,
		function(Buffer: buffer, Offset: number, Length: number, Current: { any }?): { any }
			const Value	: { any }	= Current or {}
			const Old	: number	= #Value
			local New	: number	= 0
			
			if buffer.readu8(Buffer, Offset) == 0 then
				New		= (Length - 1) // Size
				Offset	+= 1
				
				for Index: number = 1, New do
					Value[Index]	= Read(Buffer, Offset)
					Offset			+= Size
				end
			else
				local Count	: number	= 0
				local Scale	: number	= 1
				
				repeat
					Offset	+= 1
					const Byte	: number	= buffer.readu8(Buffer, Offset)
					New		+= Byte % 0x80 * Scale
					Scale	*= 0x80
				until Byte < 0x80
				
				Scale	= 1
				
				repeat
					Offset	+= 1
					const Byte	: number	= buffer.readu8(Buffer, Offset)
					Count	+= Byte % 0x80 * Scale
					Scale	*= 0x80
				until Byte < 0x80
				
				Offset	+= 1
				
				for _ = 1, Count do
					local Index	: number	= 0
					
					Scale	= 1
					
					repeat
						const Byte	: number	= buffer.readu8(Buffer, Offset)
						Index	+= Byte % 0x80 * Scale
						Scale	*= 0x80
						Offset	+= 1
					until Byte < 0x80
					
					Value[Index]	= Read(Buffer, Offset)
					Offset			+= Size
				end
			end
			
			for Index: number = New + 1, Old do Value[Index] = nil end

			return Value
		end,
		function(Value: { any }, Marks: marks, Partial: boolean): ( number, number? )
			const Length	: number	= #Value
			const Full		: number	= 1 + Length * Size

			if not Partial then return Full, nil end

			local Count	: number	= 0
			local Bytes	: number	= 0

			for Slot: number = 1, Marks.Count do
				const Index	: number	= Marks[Slot]

				if Index <= Length then
					Count	+= 1
					Bytes	+= VARSIZE(Index)
				end
			end

			Bytes	+= 1 + VARSIZE(Length) + VARSIZE(Count) + Count * Size

			if Bytes < Full then return Bytes, Count end

			return Full, nil
		end,
		function(Buffer: buffer, Offset: number, Value: { any }, Marks: marks, Count: number?): ()
			const Length	: number	= #Value

			if not Count then
				buffer.writeu8(Buffer, Offset, 0)
				Offset	+= 1

				for Index: number = 1, Length do
					Write(Buffer, Offset, Value[Index])
					Offset	+= Size
				end

				return
			end

			buffer.writeu8(Buffer, Offset, 1)
			Offset	= VARINT(Buffer, VARINT(Buffer, Offset + 1, Length), Count)

			for Slot: number = 1, Marks.Count do
				const Index	: number	= Marks[Slot]

				if Index <= Length then
					Offset	= VARINT(Buffer, Offset, Index)
					Write(Buffer, Offset, Value[Index])
					Offset	+= Size
				end
			end
		end,
	}
end
