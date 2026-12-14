// app_blob.s - embeds the application image (built separately) in the
// kernel's read-only data. build.sh assembles this with -I pointing at the
// directory that holds the chosen app.bin.
.section .rodata
.balign 16
.global app_image, app_image_end
app_image:
    .incbin "app.bin"
app_image_end:
