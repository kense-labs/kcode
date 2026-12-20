local M = {}

export type Metrics = { radius: number, inset: number, pad: number, control: number, gap: number, group: number, blur: number }

local function n(token: string, fallback: number): number
	return (ui.theme.get(token) :: number?) or fallback
end

function M.metrics(): Metrics
	return {
		radius = n("kcode.island.radius", 12),
		inset = n("kcode.island.inset", 6),
		pad = n("kcode.island.pad", 4),
		control = n("kcode.island.control", 24),
		gap = n("kcode.island.gap", 2),
		group = n("kcode.island.group", 8),
		blur = n("kcode.island.blur", 20),
	}
end

function M.thickness(): number
	local m = M.metrics()
	return m.control + m.pad * 2
end

function M.glass(props: { [any]: any }): { [any]: any }
	props.rounded = "$kcode.island.radius"
	props.bg = "$kcode.island.tint"
	props.backdrop_blur = "$kcode.island.blur"
	props.shadow = "$kcode.island.shadow"
	return props
end

return M
