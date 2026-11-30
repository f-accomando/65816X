# Sources of the boards, after rtl/files.f. Only synthesis and place and route read this list
# (make pnr). sim/vsim.py does not read it: these files may use more of Verilog.
rtl/board/ulx3s_top.v
rtl/video/vid_timing.v
rtl/video/vid_linebuf.v
rtl/video/vid_top.v
