local control = require("@self/control")

local M = {}

M.HEIGHT = 20

export type Props = {
	label: () -> string,
	open: () -> boolean,
	on_click: () -> (),
	class: string?,
	place: { [string]: any }?,
}

function M.FoldButton(props: Props): Node
	local node: { [any]: any } = {
		label = props.label,
		expanded = props.open,
		class = props.class,
		h = M.HEIGHT,
		px = "$kcode.space.tight",
		items = "center",
		rounded = "$radius.sm",
		bg = "$kcode.secondary.bg",
		color = "$text.secondary",
		hover = { bg = "$kcode.secondary.hover", color = "$text.primary" },
		active = { bg = "$kcode.secondary.active", color = "$text.primary" },
		focus = control.ring,
		cursor = "pointer",
		selectable = false,
		on_click = props.on_click,
		ui.text {
			props.label,
			text_size = "$font.size.xs",
			weight = "$font.weight.medium",
		},
	}
	for k, v in props.place or {} do
		node[k] = v
	end
	return ui.button(node)
end

return M
