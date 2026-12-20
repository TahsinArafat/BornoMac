//! Offline QA; only the bundled public words and synthetic readings are used.
use borno_core::{transliterate_with_profile, Profile};
use borno_lexicon::{Lexicon, Query, QueryId, SEED_TSV};
use std::{collections::BTreeSet, env, fs, hint::black_box, time::Instant};

fn id() -> QueryId {
    QueryId {
        session: 1,
        activation: 1,
        composition: 1,
        settings: 1,
        lexicon: 1,
    }
}

fn main() {
    let mut tsv = fs::read_to_string(env::args().nth(1).expect("pack file")).unwrap();
    tsv.push('\n');
    tsv.push_str(SEED_TSV);
    let index = Lexicon::from_tsv_with_written(1, &tsv).unwrap();
    let words: BTreeSet<&str> = tsv.lines().filter_map(|l| l.split('\t').nth(1)).collect();
    let mut hits = 0;
    let mut tested = 0;
    let mut duration = Vec::new();
    // Stride across sorted unique words. These are synthetic, one-error
    // probes for the supported confusion classes, NOT user-accuracy data.
    for target in words.iter().step_by(17) {
        let edit = target.char_indices().find_map(|(at, c)| {
            let substitute = match c {
                'ষ' => 'শ',
                'শ' => 'স',
                'স' => 'ষ',
                'ন' => 'ণ',
                'ণ' => 'ন',
                'ি' => 'ী',
                'ী' => 'ি',
                'ু' => 'ূ',
                'ূ' => 'ু',
                'ই' => 'ঈ',
                'ঈ' => 'ই',
                'উ' => 'ঊ',
                'ঊ' => 'উ',
                _ => return None,
            };
            let mut wrong = target.to_string();
            wrong.replace_range(at..at + c.len_utf8(), &substitute.to_string());
            (!words.contains(wrong.as_str())).then_some(wrong)
        });
        let Some(mistype) = edit else {
            continue;
        };
        let Ok(q) = Query::written(id(), &mistype) else {
            continue;
        };
        let start = Instant::now();
        let r = black_box(index.suggest(&q)).unwrap();
        duration.push(start.elapsed().as_nanos());
        assert_eq!(&*r.options()[0].text, mistype);
        hits += usize::from(r.options().iter().skip(1).any(|c| &*c.text == *target));
        tested += 1;
    }
    duration.sort_unstable();
    println!("synthetic one-confusion top-5 {hits}/{tested}, literal retained {tested}/{tested}; lookup p95={}ns p99={}ns", duration[(tested-1)*95/100], duration[(tested-1)*99/100]);
    for (raw, expected) in [
        ("matrrivasha", "মাতৃভাষা"),
        ("bhasha", "ভাষা"),
        ("bish", "বিষ"),
        ("din", "দিন"),
    ] {
        let literal = transliterate_with_profile(raw, Profile::Borno);
        let result = index
            .suggest(&Query::new(id(), raw, &literal).unwrap())
            .unwrap();
        let shown: Vec<&str> = result.options().iter().map(|c| c.text.as_ref()).collect();
        println!("{raw}: {shown:?}");
        assert_eq!(shown[0], literal);
        assert!(shown.contains(&expected), "missing {expected}");
    }
}
