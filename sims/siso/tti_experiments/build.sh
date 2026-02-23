#!/bin/bash
cd /opt/tt-ran/tt/cmake_targets
#./build_oai --gNB --nrUE
./build_oai -w SIMU --gNB --nrUE -C
pid=$!
echo $pid > pid.txt