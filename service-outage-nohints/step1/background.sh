#!/bin/bash
# Runs when the candidate clicks Start: begin the interview clock.
until [ -f /tmp/.lab_ready ]; do sleep 1; done
date +%s > /tmp/lab_start_epoch
