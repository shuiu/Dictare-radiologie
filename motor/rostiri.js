// Cum se rostesc semnele și prescurtările RM, pe litere în română și în engleză. Se caută pe sunet, vezi find() în nucleu.js.
'use strict';
const SEMNE = [['punct', 'punct'], ['virgulă', 'virgulă'], ['linie nouă', 'linie nouă'], ['linie nouă', 'linia nouă'], ['rând nou', 'rând nou'], ['paragraf nou', 'paragraf nou'], ['două puncte', 'două puncte'], ['punct și virgulă', 'punct și virgulă'],
  ['deschide paranteza', 'deschide paranteza'], ['închide paranteza', 'închide paranteza']].map(([to, say]) => ({ to, say, sign: true }));
// T1 și T2 seamănă cu „de unu”, „de doi”; cele din AFTER sunt și cuvinte sau silabe obișnuite, deci cer înainte un cuvânt ca „secvență” sau „semnal”
const ABBR = {
  T1: 't1;te unu;ti uan;te una', T2: 't2;te doi;ti tu', 'T2*': 'te doi stea;te doi star;ti tu star',
  PDFS: 'pe de fe se;pe de ef es;pi di ef es;pe de fat sat;pdfs;pe dfs;pe dfse;pdf s;pd fs;pdf es;pdf ies;pdf', PD: 'pd;pe de;pi di',
  FLAIR: 'fler;fleăr;flair;fleir', STIR: 'stir;stil;ster', DWI: 'dwi;dvi;dvii;de wei;dwei;de ve i;de dublu ve i;di dabliu ai;de vi ai;de dublu ve', ADC: 'adc;a de ce;ei di si',
  TSE: 'tse;te se e;ti es i;te es e', FSE: 'fse;fe se e;ef es i;ef es e', GRE: 'gre;ge re e;gi ar i;ge er e', SWI: 'swi;se ve i;es dabliu ai;se dublu ve i;es ve i;es dublu ve i',
  TOF: 'tof;te o fe;ti o ef', MRCP: 'mrcp;me re ce pe;em ar si pi;em er ce pe', MPRAGE: 'em pi reigi;em pi reij;em pe rage', VIBE: 'vaib;vibe;vaibe', DIXON: 'dixon;dicson;difon', DTI: 'dti;de te i;di ti ai', PWI: 'pwi;pe ve i;pi dabliu ai',
  FS: 'fs;fe se;ef es;fat sat', CISS: 'cis', MIP: 'mip;em ai pi', SPAIR: 'speăr;sper', SPIR: 'spir', FOV: 'fov', MRA: 'me re a;em ar ei', FFE: 'fe fe e;ef ef e',
};
Object.assign(ABBR, { CT: 'ce te;cete', RMN: 're me ne;er em en;eremene;rmn' });
const ANY = new Set(['CT', 'RMN']); // și în afara examinărilor RM
const AFTER = new Set(['PD', 'FS', 'CISS', 'MIP', 'SPAIR', 'SPIR', 'FOV', 'MRA', 'FFE', 'TOF']);
const PRESCURTARI = Object.entries(ABBR).flatMap(([to, l]) => l.split(';').map(say => ({ to, say })));
// se vorbește despre o examinare RM?
const MR = /secven|semnal|ponder|\brmn\b|\birm\b|difuzi|gradient|spin[ -]echo|\bhart[aă]\b|flair|\bt[12]\b|supresi|angiogra/i;
const BEFORE = /^(secven|ponder|achizi|(hiper|hipo|izo)?semnal|imagin|reconstruc|angiogra|t[12]\*?$|pd$|tse$|fse$|gre$|stir$|flair$|c[âa]mp|vedere$|și$)/i;
const UNIT = /^(mm|cm|ml|milimetr|centimetr|ori|noduli|virgulă|pe|sau|din)/i;
if (typeof module !== 'undefined') module.exports = { SEMNE, PRESCURTARI, AFTER, MR, BEFORE, UNIT, ABBR, ANY };
