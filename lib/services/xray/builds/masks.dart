import '../../../models/settings.dart'
    show Fragment, NoiseType, Range, UdpNoise;
import '../stream.dart' as stream;

/// The TCP fragment masks of the [fragments] settings; [packets] replaces every card's packets.
List<stream.Fragment> fragmentMasks(
  List<Fragment> fragments, {
  String? packets,
}) => [
  for (final f in fragments)
    stream.Fragment(
      packets: packets ?? f.packets.xray,
      lengths: f.lengths.map((r) => r.xray).toList(),
      delays: f.delays.map((r) => r.xray).toList(),
      maxSplit: f.maxSplit?.xray,
    ),
];

/// The UDP noise mask of the [noises] settings (each packet repeated `count` times), reset
/// every [reset].
stream.Noise noiseMask(List<UdpNoise> noises, Range reset) => stream.Noise(
  reset: reset.xray,
  noise: [
    for (final n in noises)
      for (var i = 0; i < n.count; i++)
        switch (n.type) {
          NoiseType.rand => stream.NoisePacket(
            rand: n.size!.xray,
            randRange: '0-255',
            delay: n.delay.xray,
          ),
          NoiseType.array => stream.NoisePacket(
            type: 'array',
            packet: n.bytes,
            delay: n.delay.xray,
          ),
          _ => stream.NoisePacket(
            type: n.type.name,
            packet: n.packet,
            delay: n.delay.xray,
          ),
        },
  ],
);
