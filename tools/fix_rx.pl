#!/usr/bin/perl
# one-shot: restore the regex escapes on the two arena "pick the opponent id out of the text" lines
use strict;
my $f = $ARGV[0];
open(my $in, '<:raw', $f) or die "open: $!";
my @l = <$in>;
close($in);
my $n = 0;
foreach my $x (@l) {
  if (index($x, '$mm = [regex]::Match([string]$json') >= 0) {
    my $a = q!'"chief"s*:s*{[^{}]*"id"s*:s*"([^"]+)"'!;
    my $b = q!'"chief"\s*:\s*\{[^{}]*"id"\s*:\s*"([^"]+)"'!;
    my $c = q!'"enemyId"s*:s*"([^"]+)"'!;
    my $d = q!'"enemyId"\s*:\s*"([^"]+)"'!;
    my $i = index($x, $a);
    if ($i >= 0) { substr($x, $i, length($a)) = $b; $n++; }
    $i = index($x, $c);
    if ($i >= 0) { substr($x, $i, length($c)) = $d; $n++; }
  }
}
open(my $out, '>:raw', $f) or die "write: $!";
print $out @l;
close($out);
print "fixed $n\n";
