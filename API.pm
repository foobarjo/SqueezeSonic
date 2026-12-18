package Plugins::SqueezeSonic::API;

use strict;
use URI::Escape qw(uri_escape_utf8);

use JSON::XS::VersionOneAndTwo;
use Digest::MD5 qw(md5_hex);
use Encode qw(encode_utf8);

use Slim::Utils::Cache;
use Slim::Utils::Log;
use Slim::Utils::Prefs;

my $cache = Slim::Utils::Cache->new('squeezesonic', 6);
my $prefs = preferences('plugin.squeezesonic');
my $log = logger('plugin.squeezesonic');

my @chars = ('A'..'Z', 'a'..'z', 0..9);

sub _salt {
	return join '', map $chars[rand @chars], 0..8;
}

# Cover addresses must not change, or LMS and browsers fetch the same picture again
# and again: their salt is chosen once, and kept
sub coverAuth {
	my $salt = $prefs->get('coverSalt');
	$prefs->set('coverSalt', $salt = _salt()) unless $salt;
	return _auth($salt);
}

sub getAuth {
	return _auth(_salt());
}

sub _auth {
	my ($salt) = @_;

	# an API key stands on its own: servers refuse it when a username comes with it
	if ( $prefs->get('auth') eq "apikey" ) {
		return "apiKey=" . uri_escape_utf8($prefs->get('apikey')) . "&v=1.11.0&f=json&c=SqueezeSonic";
	}

	my $auth;
	my $user = uri_escape_utf8($prefs->get('username'));
	my $pass = $prefs->get('password');
	if ( $prefs->get('auth') eq "password" ) {
		$pass = uri_escape_utf8($pass);
		$auth = "u=$user&p=$pass&v=1.11.0&f=json&c=SqueezeSonic";
		return $auth;
	}
        my $token = md5_hex(encode_utf8($pass . $salt));
	$auth = "u=$user&t=$token&s=$salt&v=1.11.0&f=json&c=SqueezeSonic";
	return $auth;
}

sub submitQuery {
	my ($class, $cb,$query) = @_;

	if (!$query){
		$query = $cb;
		$cb = $class;
	}
	my $auth =  getAuth();
        my $server = $prefs->get('suburl');

	my $url = $server . "/rest/" . $query . "&$auth";
	Slim::Networking::SimpleAsyncHTTP->new(
		sub {
			my $response = shift;
			my $result = eval { from_json($response->content) };
			
			$result ||= {};

			$cb->($result);
		},

		sub {
			$cb->( { error => $_[1] } );
		}

	)->get($url);
}

sub cacheGet {
	my ($item) = @_ ;
		
	return $cache->get($item);

}

sub cacheSet {
	my ($class,$name,$object,$time) = @_ ;
	if ( !$time && ref $name eq 'HASH' ) {
		$time = $object;
                $object = $name;
		$name = $class;
        }
	$cache->set($name,$object,$time);
}
sub cacheRemove {
	my ($class, $id) = @_;
	$cache->remove($id);
}

sub cacheClear {
	my ($class, $id) = @_;
	$cache->clear();
}

# track from the cache only, undef if it has to be fetched
sub cachedSong {
	my ($class, $key) = @_;

	my $track = cacheGet("getSong" . $key);
	return ref $track eq 'HASH' && $track->{id} ? $track : undef;
}

# $key is the part of the track URL after "://", i.e. <id>-<bitrate>.<format>
sub getSong {
	my ($class, $cb, $key) = @_;

	my $cached = $class->cachedSong($key);
	return $cb->($cached) if $cached;

	my ($id) = $key =~ m{^(.*)-};

	submitQuery(sub {
		my $song = shift->{'subsonic-response'}->{song};

		return $cb->({}) unless $song;

		Plugins::SqueezeSonic::Plugin::_withAlbumCover($song, sub {
			$song->{image} = Plugins::SqueezeSonic::Plugin::_getImage(Plugins::SqueezeSonic::Plugin::_trackCover($song));
			cacheSet("getSong" . $key, $song, $prefs->get('tmusic'));
			$cb->($song);
		});
	}, "getSong?id=" . uri_escape_utf8($id));
}

sub get {
        my ($class, $cb, $command, $id, $timeout, $params) = @_;

	# the same list differs between servers, users and parameters; songs are also
	# cached elsewhere under their plain name
	my $key = $command . $id;
	$key .= md5_hex(encode_utf8(join "\n", $prefs->get('suburl'), $prefs->get('username'), $prefs->get('apikey'), $params)) if $command ne 'getSong';

        my $cached = cacheGet($key) || "nc";
        if ($cached eq "nc") {
                my $query = $command . "?" . $params;
                submitQuery(sub {
                        my $result = shift;
			# do not remember failures
			my $status = $result->{'subsonic-response'}->{status};
			__PACKAGE__->cacheSet($key, $result, $timeout) if $status eq 'ok';
                        $cb->($result);

                }, $query);
        }
        else {
                $cb->($cached);
        }
}

1;

