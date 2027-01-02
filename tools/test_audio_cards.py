#!/usr/bin/env python3
"""usb/audio/gen_config.sh on sound cards that Dessert has met. Part of tools/test_audio_config.sh.

Each card is what the laptop's /proc/asound/cards, /proc/asound/pcm and /proc/bus/input/devices say; WANT is what the audio HAL must be told.
"""
import pathlib
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

AUDIO = pathlib.Path(__file__).resolve().parent.parent / 'usb/audio'
# The HAL refuses a file in which one of these is missing
FIELDS = {'Speaker': ['PlaybackPCM'], 'Headphone': ['PlaybackPCM', 'JackDev', 'JackSwitch'],
          'InternalMic': ['CapturePCM', 'IntrinsicSensitivity', 'RampUpMs'], 'Mic': ['CapturePCM', 'CaptureMixerElem', 'JackDev'],
          'HDMI': ['PlaybackPCM', 'JackDev', 'PlaybackChannels']}
P, C = 'playback 1', 'capture 1'


def sof(device, name, *ways):
    return f'00-{device:02}: {name} (*) :  : ' + ' : '.join(ways)


def hda(card, device, name, *ways):
    return f'{card:02}-{device:02}: {name} : {name} : ' + ' : '.join(ways)


# title: (cards as (number, id, name), the one that is ours, PCM devices, jacks after our card's name, WANT)
# WANT: devices for the speakers, the headphones, the microphones in the lid (or (card, device)) and in the headset, HDMI; both jacks
CARDS = {
    'HP ENVY 13-aq0xxx (SOF, HD audio)': (
        [(0, 'sofhdadsp', 'sof-hda-dsp')], 0,
        [sof(0, 'HDA Analog', P, C), sof(3, 'HDMI1', P), sof(4, 'HDMI2', P), sof(5, 'HDMI3', P), sof(6, 'DMIC', C), sof(7, 'DMIC16kHz', C),
         sof(31, 'HDA Analog Deep Buffer', P)], ['Mic', 'Headphone', 'HDMI/DP,pcm=3'],
        (0, 0, 6, 0, [3, 4, 5], 'Headphone', 'Mic')),
    'ThinkBook Plus G5 (SOF, Meteor Lake)': (
        [(0, 'sofhdadsp', 'sof-hda-dsp')], 0,
        [sof(0, 'HDA Analog', P, C), sof(3, 'HDMI1', P), sof(4, 'HDMI2', P), sof(5, 'HDMI3', P), sof(6, 'DMIC Raw', C),
         sof(31, 'Deepbuffer HDA Analog', P)], ['Mic', 'Headphone'],
        (0, 0, 6, 0, [3, 4, 5], 'Headphone', 'Mic')),
    'a Chromebook with an RT5682 (SOF, one jack, one HDMI, 16 kHz microphones only)': (
        [(0, 'sofrt5682', 'sof-rt5682')], 0, [sof(0, 'Headset', P, C), sof(5, 'HDMI1', P), sof(7, 'DMIC16kHz', C)], ['Headset Jack'],
        (0, 0, 7, 0, [5], 'Headset Jack', 'Headset Jack')),
    'Surface Laptop 7 (SoundWire, speakers of their own)': (
        [(0, 'sofsoundwire', 'sof-soundwire')], 0,
        [sof(0, 'Jack Out', P), sof(1, 'Jack In', C), sof(2, 'Speaker', P), sof(5, 'HDMI1', P), sof(6, 'HDMI2', P), sof(7, 'HDMI3', P),
         sof(31, 'Deepbuffer Jack Out', P), sof(35, 'Deepbuffer Speaker', P)], ['Headset Jack'],
        (2, 0, 1, 1, [5, 6, 7], 'Headset Jack', 'Headset Jack')),
    'Latitude 7320 Detachable (SoundWire, no jack known yet)': (
        [(0, 'sofsoundwire', 'sof-soundwire')], 0,
        [sof(0, 'Jack Out', P), sof(1, 'Jack In', C), sof(2, 'Speaker', P), sof(5, 'HDMI1', P), sof(6, 'HDMI2', P), sof(7, 'HDMI3', P),
         sof(31, 'Deepbuffer Jack Out', P), sof(35, 'Deepbuffer Speaker', P)], [],
        (2, 0, 1, 1, [5, 6, 7], 'Headphone Mic', 'Headphone Mic')),
    'Latitude 7320 Detachable (SoundWire, report 8a5e3288: the microphones are called so)': (
        [(0, 'sofsoundwire', 'sof-soundwire')], 0,
        [sof(0, 'Jack Out', P), sof(1, 'Jack In', C), sof(2, 'Speaker', P), sof(4, 'Microphone', C), sof(5, 'HDMI 1', P), sof(6, 'HDMI 2', P),
         sof(7, 'HDMI 3', P), sof(31, 'Jack Out DeepBuffer', P)], ['Headset Jack'],
        (2, 0, 4, 1, [5, 6, 7], 'Headset Jack', 'Headset Jack')),
    'Yoga Slim 7 14ILL10 (SoundWire, CS42L43)': (
        [(0, 'sofsoundwire', 'sof-soundwire')], 0,
        [sof(0, 'Jack Out', P), sof(1, 'Jack In', C), sof(2, 'Speaker', P), sof(5, 'HDMI1', P), sof(6, 'HDMI2', P), sof(7, 'HDMI3', P),
         sof(10, 'DMIC Raw', C), sof(31, 'Deepbuffer Jack Out', P)], ['Jack'],
        (2, 0, 10, 1, [5, 6, 7], 'Jack', 'Jack')),
    'Aspire A515-46 (AMD: HDMI is card 0; no microphone jack)': (
        [(0, 'Generic', 'HD-Audio Generic'), (1, 'Generic_1', 'HD-Audio Generic')], 1,
        [hda(0, 3, 'HDMI 0', P), hda(1, 0, 'ALC255 Analog', P, C)], ['HDMI/DP,pcm=3', 'Front Headphone'],
        (0, 0, 0, 0, [], 'Front Headphone', 'Front Headphone')),
    'an NVIDIA card before ours': (
        [(1, 'Generic', 'HD-Audio Generic'), (0, 'NVidia', 'HDA NVidia')], 0,
        [hda(0, 3, 'HDMI 0', P), hda(1, 0, 'ALC256 Analog', P, C), hda(1, 1, 'ALC256 Digital', P)], ['Headphone', 'Mic'],
        (0, 0, 0, 0, [], 'Headphone', 'Mic')),
    'IdeaPad 5 Pro 14ACN6 (AMD: the microphones are a card of their own)': (
        [(0, 'Generic', 'HD-Audio Generic'), (2, 'acp', 'acp')], 0,
        [hda(0, 0, 'ALC257 Analog', P, C), '02-00: DMIC capture dmic-hifi-0 :  : ' + C], ['Mic', 'Headphone'],
        (0, 0, ('acp', 0), 0, [], 'Headphone', 'Mic')),
    'a card with a Speaker device and nothing else': (
        [(0, 'amp', 'Smart Amp')], 0, [sof(4, 'Speaker', P)], [], (4, 4, None, None, [], 'Headphone Mic', 'Headphone Mic')),
    'a name with & and /': (
        [(0, 'BW', 'B&W 5/8')], 0, [hda(0, 0, 'X Analog', P, C)], ['Headphone', 'Mic'], (0, 0, 0, 0, [], 'Headphone', 'Mic')),
    # only the names are ours, the numbers stay the template's
    'a card that tells nothing': ([(0, 'Weird', 'Weird card')], 0, None, [], (0, 0, None, None, [3, 7, 8], 'Headphone Mic', 'Headphone Mic')),
}


def make(folder, cards, ours, pcm, jacks, amplifiers=()):
    """gen_config.sh for one card: (its folder, what it printed)"""
    number, ident, name = cards[ours]
    folder.mkdir()
    (folder / 'cards').write_text(''.join(f'{n:2} [{i:15}]: driver - {text}\n                      more about it\n' for n, i, text in cards))
    if pcm is not None:
        (folder / 'pcm').write_text(''.join(line + '\n' for line in pcm))
    for n, i, _ in cards:
        if i != 'acp':
            (folder / f'card{n}').mkdir()
            (folder / f'card{n}/codec#0').write_text('Codec: Test\n')
    (folder / 'inputs').write_text('N: Name="Lid Switch"\n' + ''.join(f'I: Bus=0000\nN: Name="{name} {jack}"\n' for jack in jacks))
    for n, chip in enumerate(amplifiers):
        (folder / f'soundwire/sdw:0:{n}:025d:{chip}:01/driver').mkdir(parents=True)
    run = subprocess.run(['sh', AUDIO / 'gen_config.sh', AUDIO / 'dessert-hda-pch', AUDIO / 'audio_default.xml', folder / 'out', 'dessert-gen', ident, name],
                         env={'PATH': '/usr/bin:/bin', 'ASOUND': str(folder), 'INPUTS': str(folder / 'inputs'),
                              'SOUNDWIRE': str(folder / 'soundwire')}, capture_output=True, text=True)
    assert run.returncode == 0 and not run.stderr, run.stdout + run.stderr
    return folder / 'out', run.stdout


def check(folder, cards, ours, pcm, jacks, want):
    _, ident, name = cards[ours]
    out, _ = make(folder, cards, ours, pcm, jacks)
    default = ET.parse(out / 'audio_default.xml').getroot()
    assert (default.findtext('soundcard'), default.findtext('audio-config-dir')) == (ident, 'dessert-gen'), 'audio_default.xml'
    config = ET.parse(out / 'dessert-gen/audio_config.xml').getroot()
    assert config.findtext('SoundCardName') == 'hw:' + ident
    hifi = config.find('HiFi')
    speaker, headphone, lid, headset, hdmi, jack, mic_jack = want
    lid_card, lid = lid if isinstance(lid, tuple) else (ident, lid)
    expect = {'Speaker/PlaybackPCM': f'hw:{ident},{speaker}', 'Headphone/PlaybackPCM': f'hw:{ident},{headphone}',
              'InternalMic/CapturePCM': f'hw:{lid_card},{lid or 0}', 'Mic/CapturePCM': f'hw:{ident},{headset or 0}',
              'Headphone/JackDev': f'{name} {jack}', 'Mic/JackDev': f'{name} {mic_jack}', 'Headphone/JackSwitch': '2'}
    for number, device in enumerate(hdmi, 1):
        expect |= {f'HDMI{number}/PlaybackPCM': f'hw:{ident},{device}', f'HDMI{number}/JackDev': f'{name} HDMI/DP,pcm={device}'}
    for path, value in expect.items():
        assert hifi.findtext(path) == value, f'{path} is {hifi.findtext(path)}, not {value}'
    assert [s.tag for s in hifi] == ['Speaker', 'Headphone', 'InternalMic', 'Mic'] + [f'HDMI{n}' for n in range(1, len(hdmi) + 1)]
    for section in hifi:
        for field in FIELDS[section.tag.rstrip('123')]:
            assert section.findtext(field), f'no {field} in {section.tag}'
    controls = {c.get('name'): c.get('value') for c in ET.parse(out / 'dessert-gen/mixer_paths.xml').getroot().findall('ctl')}
    for control, value in {'Speaker Playback Volume': '87 87', 'Headphone Playback Volume': '87 87', 'Speaker Playback Switch': '1 1',
                           'Bass Speaker Playback Switch': '1 1', 'Mic Capture Switch': '1 1', 'Headset Mic Capture Switch': '1 1'}.items():
        assert controls.get(control) == value, f'{control}: {controls.get(control)}'
    ET.parse(out / 'dessert-gen/volume_curves.xml')


def soundwire(folder):
    """the switches of SoundWire chips: how many amplifiers there are, and that other cards do not get any of it"""
    folder.mkdir()
    pcm = [sof(0, 'Jack Out', P), sof(2, 'Speaker', P), sof(4, 'Microphone', C)]
    def mixer(name, ident, amplifiers):
        out, _ = make(folder / name, [(0, ident, 'a card')], 0, pcm, [], amplifiers)
        root = ET.parse(out / 'dessert-gen/mixer_paths.xml').getroot()
        # every name once in its place
        for place in [root, *root.findall('path')]:
            names = [c.get('name') for c in place.findall('ctl')]
            assert len(names) == len(set(names)), names
        return {None: {c.get('name'): c.get('value') for c in root.findall('ctl')}} | {
            p.get('name'): {c.get('name'): c.get('value') for c in p.findall('ctl')} for p in root.findall('path')}
    one, two, none = mixer('one', 'sofsoundwire', ['1316']), mixer('two', 'sofsoundwire', ['1308', '1308']), mixer('none', 'sofhdadsp', ['1316'])
    speaker = {k: v for k, v in one['Speaker'].items() if k.startswith('rt1')}
    assert speaker == {'rt1316-1 RX Channel Select': 'L,R', 'rt1316-1 DAC Switch': '1 1'}, speaker
    speaker = {k: v for k, v in two['Speaker'].items() if k.startswith('rt1')}
    assert speaker == {f'rt1308-{n} {what}': value for n, side in ((1, 'LL'), (2, 'RR'))
                       for what, value in (('RX Channel Select', side), ('DAC L Switch', '1'), ('DAC R Switch', '1'))}, speaker
    for card in one, two:
        assert card[None]['rt714 ADC 22 Mux'] == 'DMIC3' and card[None]['Master Playback Volume'] == '87'
        assert card['InternalMic']['rt714 FU02 Capture Switch'] == '1 1 1 1' and card['Mic']['rt711 FU0F Capture Switch'] == '1 1'
        assert 'Speaker Playback Switch' in card['Speaker'] and 'start' not in card
    assert not [k for place in none.values() for k in place if k.startswith('rt')]


def microphone_level(folder):
    """A Realtek microphone chip on SoundWire already amplifies by 18 dB and more (soundwire.txt): the sound service adds nothing there.
    Its own gain is (-600 - IntrinsicSensitivity) / 100 dB. Everything else keeps the template's 20 dB."""
    folder.mkdir()
    def gain(name, ident, microphone, chips):
        out, _ = make(folder / name, [(0, ident, 'a card')], 0, [sof(0, 'Jack Out', P), sof(1, 'Jack In', C), sof(4, microphone, C)], [], chips)
        text = ET.parse(out / 'dessert-gen/audio_config.xml').getroot().findtext('HiFi/InternalMic/IntrinsicSensitivity')
        return (-600 - int(text)) / 100
    for chip in '0712', '1712', '0713', '0714', '0715', '0721', '0722':
        assert gain(chip, 'sofsoundwire', 'Microphone', [chip]) == 0, chip
    assert gain('pc', 'sofsoundwire', 'DMIC Raw', ['0712']) == 20, 'microphones at the PC itself, beside such a chip'
    assert gain('other', 'sofsoundwire', 'Microphone', ['0711', '1316']) == 20, 'a microphone chip of another maker'
    assert gain('hda', 'sofhdadsp', 'DMIC', []) == 20, 'an HD audio card'


def the_template(folder):
    """a card called PCH, for which hook.sh does not even ask, gets the template itself"""
    out, _ = make(folder, [(0, 'PCH', 'HDA Intel PCH')], 0,
                  [hda(0, 0, 'ALC3254 Analog', P, C), hda(0, 3, 'HDMI 0', P), hda(0, 7, 'HDMI 1', P), hda(0, 8, 'HDMI 2', P)], ['Headphone Mic'])
    for name in 'audio_config.xml', 'volume_curves.xml':
        assert (out / 'dessert-gen' / name).read_bytes() == (AUDIO / 'dessert-hda-pch' / name).read_bytes(), name


def laptop(folder, name):
    """laptop.sh with this laptop's list; -> (its HiFi section, {path: {control: value}})"""
    folder = folder / name
    folder.mkdir(parents=True)
    run = subprocess.run(['sh', AUDIO / 'laptop.sh', AUDIO / f'laptop_{name}.txt', AUDIO / 'dessert-hda-pch', folder, 'sofsoundwire', 'sof-soundwire'],
                         env={'PATH': '/usr/bin:/bin'}, capture_output=True, text=True)
    assert run.returncode == 0 and not run.stderr, run.stdout + run.stderr
    assert sorted(f.name for f in folder.iterdir()) == ['audio_config.xml', 'mixer_paths.xml']
    config = ET.parse(folder / 'audio_config.xml').getroot()
    assert config.findtext('SoundCardName') == 'hw:sofsoundwire' and 'PCH' not in ET.tostring(config, 'unicode')
    hifi = config.find('HiFi')
    for section in hifi:
        for field in FIELDS[section.tag.rstrip('123')]:
            assert section.findtext(field), f'no {field} in {section.tag}'
    paths = {p.get('name'): {c.get('name'): c.get('value') for c in p.findall('ctl')} for p in ET.parse(folder / 'mixer_paths.xml').getroot().findall('path')}
    assert list(paths) == ['Speaker', 'Headphone', 'Mic', 'InternalMic', 'HDMI1', 'HDMI2', 'HDMI3']
    return hifi, paths


def single_laptops(folder):
    """the lists and files for single laptops"""
    for file in AUDIO.glob('*.xml'):
        ET.parse(file)
    screens = {f'HDMI{n}/PlaybackPCM': f'hw:sofsoundwire,{n + 4}' for n in (1, 2, 3)} | {f'HDMI{n}/JackDev': f'sof-soundwire HDMI/DP,pcm={n + 4}' for n in (1, 2, 3)}
    jack = {'Headphone/JackDev': 'sof-soundwire Headset Jack', 'Mic/JackDev': 'sof-soundwire Headset Jack'}
    for name, devices, element in ('latitude_7320', (2, 0, 4, 1), 'rt711 FU0F'), ('surface_laptop_7', (2, 2, 4, 4), 'Capture'):
        hifi, paths = laptop(folder, name)
        uses = zip(('Speaker/PlaybackPCM', 'Headphone/PlaybackPCM', 'InternalMic/CapturePCM', 'Mic/CapturePCM'), devices)
        for path, value in ({use: f'hw:sofsoundwire,{n}' for use, n in uses} | screens | jack | {'Mic/CaptureMixerElem': element}).items():
            assert hifi.findtext(path) == value, f'{name}: {path} is {hifi.findtext(path)}'
        if name == 'latitude_7320':
            assert paths['Speaker'] == {'rt1316-1 RX Channel Select': 'L,R', 'rt1316-1 DAC Switch': '1 1'}
            assert paths['Mic'] == {'rt711 ADC 22 Mux': 'MIC2', 'rt711 FU0F Capture Volume': '57 57', 'rt711 FU0F Capture Switch': '1 1'}
            assert paths['InternalMic'] == {'rt714 ADC 22 Mux': 'DMIC3', 'rt714 ADC 23 Mux': 'DMIC4', 'rt714 FU02 Capture Volume': '47 47 47 47',
                                            'rt714 FU02 Capture Switch': '1 1 1 1'}
        else:
            assert paths['Speaker'] == {f'rt1320-{n} OT23 {side} Switch': '1' for n in (1, 2) for side in 'LR'}
            assert paths['Mic'] == {'rt721 FU0F Capture Switch': '1 1', 'rt721 FU0F Capture Volume': '50 50'}
            assert paths['InternalMic'] == {f'rt1320-{n} FU Capture {what}': value for n in (1, 2) for what, value in (('Switch', '1 1 1 1'), ('Volume', '50 50 50 50'))}
        assert not paths['Headphone'] and not paths['HDMI1']
    bridge = ET.parse(AUDIO / 'mixer_paths_sdw_cs42l43_bridge.xml').getroot()
    controls = {c.get('name'): c.get('value') for c in bridge.iter('ctl')}
    assert controls['cs42l43 ASPTX1 Input'] == 'DP6RX1' and controls['cs42l43 Headphone Digital Volume'] == '229 229'     # 0 is silence


def main():
    failed = 0
    with tempfile.TemporaryDirectory() as work:
        tests = {title: (check, *card) for title, card in CARDS.items()}
        tests |= {'the template is right for a card called PCH': (the_template,), 'the settings for single laptops': (single_laptops,),
                  'the switches of SoundWire chips': (soundwire,), 'how loud microphones are': (microphone_level,)}
        for number, (title, (test, *args)) in enumerate(tests.items()):
            try:
                test(pathlib.Path(work) / str(number), *args)
                print('ok  ', title)
            except (AssertionError, ET.ParseError) as e:
                failed += 1
                print('FAIL', title + ':', e)
    sys.exit(failed > 0)


if __name__ == '__main__':
    main()
