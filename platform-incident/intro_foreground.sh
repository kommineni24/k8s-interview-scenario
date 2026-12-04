#!/bin/bash
echo "Preparing the lab environment, please wait..."
until [ -f /tmp/.lab_ready ]; do sleep 1; done
clear
exec bash
