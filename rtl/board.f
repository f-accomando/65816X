# Sources of the boards, after rtl/files.f. Only synthesis and place and route read this list
# (make pnr). sim/vsim.py does not read it: these files may use more of Verilog.
rtl/board/audio_dac.v
rtl/board/ulx3s_top.v
rtl/video/vid_timing.v
rtl/video/vid_linebuf.v
rtl/video/vid_top.v
rtl/video/vid_level.v
rtl/video/tmds_enc.v
rtl/video/vid_dvi.v
rtl/board/pll_video.v
rtl/board/hdmi_phy_ecp5.v
rtl/board/sdram_phy_ecp5.v
rtl/sdram_bist.v
