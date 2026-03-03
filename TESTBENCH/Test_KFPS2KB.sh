#!/bin/sh
set -eu

iverilog -o tb_kfps2kb.vvp \
    KFPS2KB_tb.sv \
    ../HDL/KFPS2KB.sv \
    ../HDL/KFPS2KB_Shift_Register.sv \
    -g2012 -DIVERILOG

vvp tb_kfps2kb.vvp
