#pragma once
/// Runs inside /usr/bin/perl, which macOS still lets read MediaRemote's now-playing state.
/// Writes one JSON object per line to stdout on every change and reads command numbers
/// (MediaRemote command ids) from stdin. Never returns.
void notchhub_now_playing_stream(void);
