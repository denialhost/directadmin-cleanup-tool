package DCT::Error;
use utf8;
use strict;
use warnings;
use overload '""' => sub { $_[0]->{message} }, fallback => 1;

sub new {
  my ($class, $message) = @_;
  return bless { message => defined $message ? "$message" : 'Error' }, $class;
}

sub throw {
  my ($class, $message) = @_;
  die $class->new($message);
}

1;
