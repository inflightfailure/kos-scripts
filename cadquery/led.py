import cadquery as cq

# === Dimensions (should match base file) ===
board_width = 60.0
board_height = 40.0


wall_thickness = 1.5
inner_depth = 7  # match base's inner_depth (board_thickness + 6)
lid_thickness = inner_depth + wall_thickness

inner_width = board_width + 1
inner_height = board_height + 1
outer_width = inner_width + wall_thickness * 2
outer_height = inner_height + wall_thickness * 2

# === Outer box ===
lid = (
    cq.Workplane("XY")
    .box(outer_width, outer_height, lid_thickness)
)
lid = lid.faces(">Z").tag("lid_top")

# === Hollow the lid ===
lid = (
    lid.faces(">Z").workplane()
    .rect(inner_width, inner_height)
    .cutBlind(-inner_depth)
)

# === LED display opening on top ===

# Compute center of the cutout relative to lid's full outer size
# last: 4.5, 6.5
cutout_offset_x = -(outer_width / 2) + wall_thickness + 5 + 10 / 2
cutout_offset_y =  (outer_height / 2) - wall_thickness - 6 - 26 / 2

led_cutout_width = 11
led_cutout_height = 26

lid = (
    lid.faces(">Z").workplane()
    .transformed(offset=(0, 0, -inner_depth))  # workplane at floor of cavity
    .center(cutout_offset_x, cutout_offset_y)
    .rect(led_cutout_width, led_cutout_height)
    .cutBlind(-inner_depth + wall_thickness)  # through the top face
)

# === Optional: internal lip to help seat lid ===
# lip_thickness = 1.0
# lip_clearance = 0.4
# lip = (
#     cq.Workplane("XY")
#     .rect(inner_width - lip_clearance, inner_height - lip_clearance)
#     .extrude(-lip_thickness)
# )
# lid = lid.union(lip)

# === Engraved Text ===
text_str = "ELECTRIC\nCHARGE"
text_size = 8  # mm font height
text_depth = 1.6  # how deep to engrave
text_offset_x = 8
text_offset_y = 0 # cutout_offset_y - 16  # 16mm below LED cutout

# Create the text as a separate Workplane
text_feature = (
    cq.Workplane("XY")
    .text(
        txt=text_str,
        fontsize=text_size,
        distance=-text_depth,
        cut=True,
        font="../fonts/ShareTechMono-Regular.ttf",
        combine=False,
        halign="center",
        valign="center"
    )
    .rotate((0, 0, 1), (0, 0, 0), 180)  # horizontal flip
    .rotate((0, 1, 0), (0, 0, 0), 180)  # vertical flip (back side text)
)

# Position the text relative to the lid top
text_feature = text_feature.translate((
    text_offset_x,
    text_offset_y,
    -wall_thickness - 2 * text_depth  # rotation doubles depth
))

# Union it into the lid
lid = lid.cut(text_feature)

# === Show lid ===
show_object(lid)
