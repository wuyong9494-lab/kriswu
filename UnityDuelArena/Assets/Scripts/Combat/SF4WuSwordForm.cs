using UnityEngine;

namespace BladeRift.SF4
{
    // Front guard on the Wu display skeleton. Humerus orientation is in the
    // right-facing combat plane, elbow and wrist in bone-local space. The
    // grip socket and finger curls always come from the bound character.
    // The knots are fitted against shoulder, head and blade samples at 60 Hz.
    // Retain each individual tick around contact to preserve the cutting edge.
    internal static class SF4WuSwordForm
    {
        internal readonly struct Pose
        {
            internal readonly int age;
            internal readonly Quaternion arm, elbow, wrist;
            internal Pose(int tick, Quaternion upper, Quaternion fore, Quaternion hand)
            {
                age=tick; arm=upper; elbow=fore; wrist=hand;
            }
            internal Pose Blend(Pose next, float t) => new Pose(age,
                Quaternion.Slerp(arm,next.arm,t),Quaternion.Slerp(elbow,next.elbow,t),
                Quaternion.Slerp(wrist,next.wrist,t));
        }

        // Small local changes at the shoulder and elbow distinguish the
        // committed and yielding preparations. The wrist and grip are
        // rigid together. Ease back before the light cut goes live at 10.
        internal static Pose ShowLine(Pose cut, int age, float pressure)
        {
            float envelope = age switch
            {
                2 => .25f,
                3 => .74f,
                4 or 5 or 6 => 1f,
                7 => .91f,
                8 => .58f,
                9 => .185f,
                _ => 0f
            };
            float u = envelope * pressure;
            if (u == 0f) return cut;
            var lead = Quaternion.AngleAxis(2.74f * u, new Vector3(-1.7f, 1f, 1.9f));
            var bend = Quaternion.AngleAxis(-8.5f * u, new Vector3(.925f, 0f, -.38f));
            var roll = Quaternion.AngleAxis(2.5f * u, Vector3.up);
            return new Pose(cut.age, cut.arm * lead, bend * cut.elbow * roll, cut.wrist);
        }

        static readonly Pose[] ready =
        {
            new Pose(0, new Quaternion(-0.141959f,0.865781f,0.479018f,0.028504f), new Quaternion(0.429494f,0.233293f,-0.055274f,0.870663f), new Quaternion(-0.103433f,0.524357f,0.192086f,0.823076f)),
        };
        // The attack tracks end at ready. Only the grounded stance lets the
        // elbow hang below the pauldron, then fold under the hilt on the catch.
        // Rest turns the elbow with the grip. Limit palm roll around the
        // forearm without counter-rotating the blade in the hand.
        static readonly Pose relaxed = new Pose(0, new Quaternion(-0.21117550f,0.89979381f,0.35825807f,-0.13201201f),
            new Quaternion(0.24006442f,0.26388679f,-0.02827162f,0.93377382f),
            new Quaternion(-0.15624060f,0.33209526f,0.10958569f,0.92373838f));
        static readonly Pose guard = new Pose(0, new Quaternion(-0.3135614f,0.8633647f,0.0816084f,-0.3868084f),
            new Quaternion(0.5192841f,0.0706025f,-0.1637774f,0.8357849f),
            new Quaternion(-0.1855607f,0.2073302f,0.0543035f,0.9589747f));
        // Short advancing cut. Solve in the same facing space as the
        // step clip. Keep the elbow folded through the lift, extend into
        // contact on age 10 and finish edge-first through age 15.
        // Fold briefly, strike the diagonal, let the point run on below the wrist.
        static readonly Pose[] stepJab =
        {
            new Pose(0, new Quaternion(-0.24616504f,0.90267915f,0.33966806f,-0.09591002f), new Quaternion(0.30528666f,0.25574320f,-0.03720006f,0.91652148f), new Quaternion(-0.17460319f,0.38150766f,0.09899791f,0.90231095f)),
            new Pose(1, new Quaternion(-0.30951880f,0.90110341f,0.30238280f,-0.02784598f), new Quaternion(0.40052723f,0.24012681f,-0.05080260f,0.88280017f), new Quaternion(-0.20730464f,0.47029430f,0.07835320f,0.85422996f)),
            new Pose(2, new Quaternion(-0.34221189f,0.89653472f,0.28113991f,0.00876700f), new Quaternion(0.44983372f,0.23070374f,-0.05787269f,0.86085780f), new Quaternion(-0.22383153f,0.51561159f,0.06691391f,0.82435834f)),
            new Pose(3, new Quaternion(-0.35316909f,0.89139132f,0.28342318f,-0.01908946f), new Quaternion(0.53802919f,0.23226540f,-0.05938062f,0.80811590f), new Quaternion(-0.24021431f,0.48695041f,0.06029270f,0.83758055f)),
            new Pose(4, new Quaternion(-0.37694690f,0.88212446f,0.28189883f,-0.01733556f), new Quaternion(0.59449383f,0.22739096f,-0.06099237f,0.76886303f), new Quaternion(-0.24807785f,0.48146554f,0.05764497f,0.83864496f)),
            new Pose(5, new Quaternion(-0.41116124f,0.86901669f,0.27475059f,0.01638712f), new Quaternion(0.60632050f,0.22234840f,-0.06417596f,0.76080095f), new Quaternion(-0.24402971f,0.50155965f,0.05883207f,0.82790471f)),
            new Pose(6, new Quaternion(-0.45200054f,0.84725663f,0.26678167f,0.08172679f), new Quaternion(0.57625569f,0.21813053f,-0.06868394f,0.78462155f), new Quaternion(-0.22618943f,0.55389048f,0.07226097f,0.79801129f)),
            new Pose(7, new Quaternion(-0.47914925f,0.81892223f,0.25911380f,0.18067212f), new Quaternion(0.50556023f,0.21889278f,-0.06737232f,0.83183879f), new Quaternion(-0.19687170f,0.62829849f,0.09647043f,0.74644222f)),
            new Pose(8, new Quaternion(-0.48643590f,0.77605001f,0.25530747f,0.30974925f), new Quaternion(0.41724413f,0.22778374f,-0.05706927f,0.87793223f), new Quaternion(-0.16921158f,0.71665263f,0.13761059f,0.66244982f)),
            new Pose(9, new Quaternion(-0.48615403f,0.70520105f,0.27295002f,0.43800003f), new Quaternion(0.37785904f,0.23939019f,-0.04858952f,0.89305876f), new Quaternion(-0.14282464f,0.80341825f,0.18518837f,0.54756324f)),
            new Pose(10, new Quaternion(-0.48036377f,0.61269870f,0.33106884f,0.53314574f), new Quaternion(0.41105143f,0.23567513f,-0.05284003f,0.87903463f), new Quaternion(-0.11687069f,0.87419121f,0.20278856f,0.42545009f)),
            new Pose(11, new Quaternion(-0.47350301f,0.55010001f,0.36873801f,0.58070401f), new Quaternion(0.46924095f,0.23266664f,-0.05781111f,0.84990413f), new Quaternion(-0.09866611f,0.90333733f,0.21236449f,0.35937166f)),
            new Pose(12, new Quaternion(-0.46266687f,0.48480357f,0.37456518f,0.64078529f), new Quaternion(0.49441338f,0.24186871f,-0.05323853f,0.83319901f), new Quaternion(-0.10589654f,0.91172048f,0.21333778f,0.33472179f)),
            new Pose(13, new Quaternion(-0.44348513f,0.40711224f,0.40394796f,0.68877182f), new Quaternion(0.50007659f,0.24523698f,-0.05126435f,0.82894765f), new Quaternion(-0.12858685f,0.91103368f,0.21447701f,0.32784550f)),
            new Pose(14, new Quaternion(-0.42273619f,0.35818589f,0.43327211f,0.71082506f), new Quaternion(0.50527428f,0.23420611f,-0.05800776f,0.82854119f), new Quaternion(-0.14568913f,0.90740566f,0.20904162f,0.33420241f)),
            new Pose(15, new Quaternion(-0.41404758f,0.35059032f,0.46346474f,0.70060792f), new Quaternion(0.53019733f,0.22115695f,-0.06665458f,0.81580485f), new Quaternion(-0.15642238f,0.89669623f,0.20105406f,0.36200161f)),
            new Pose(16, new Quaternion(-0.40008488f,0.36670392f,0.49013281f,0.68207781f), new Quaternion(0.54523959f,0.22028163f,-0.06740795f,0.80600618f), new Quaternion(-0.15636310f,0.88009812f,0.19666820f,0.40286411f)),
            new Pose(17, new Quaternion(-0.37075727f,0.39974495f,0.50043531f,0.67253812f), new Quaternion(0.53006742f,0.22199005f,-0.06611167f,0.81570717f), new Quaternion(-0.15518869f,0.86921646f,0.19370205f,0.42761984f)),
            new Pose(18, new Quaternion(-0.33914465f,0.44203660f,0.50347436f,0.66037725f), new Quaternion(0.50715634f,0.22517054f,-0.06358292f,0.82948652f), new Quaternion(-0.15267632f,0.86306269f,0.19205827f,0.44150465f)),
            new Pose(19, new Quaternion(-0.31157778f,0.49307956f,0.50310667f,0.63771115f), new Quaternion(0.48944464f,0.22899900f,-0.06065434f,0.83924040f), new Quaternion(-0.14884120f,0.85774165f,0.19046298f,0.45370630f)),
            new Pose(20, new Quaternion(-0.28708643f,0.55333211f,0.49592975f,0.60453175f), new Quaternion(0.46977915f,0.23230360f,-0.05797948f,0.84969463f), new Quaternion(-0.14804568f,0.84965526f,0.18916112f,0.46945339f)),
            new Pose(21, new Quaternion(-0.26436247f,0.61762894f,0.47903003f,0.56495770f), new Quaternion(0.44127035f,0.23531958f,-0.05484738f,0.86423199f), new Quaternion(-0.15051624f,0.83814883f,0.18717263f,0.48971197f)),
            new Pose(22, new Quaternion(-0.24947997f,0.67450778f,0.45677034f,0.52360277f), new Quaternion(0.41182327f,0.23927363f,-0.05099612f,0.87780927f), new Quaternion(-0.15494683f,0.82595855f,0.18394427f,0.50985141f)),
            new Pose(23, new Quaternion(-0.24397398f,0.71645993f,0.43488801f,0.48788758f), new Quaternion(0.38624399f,0.24290793f,-0.04762734f,0.88856230f), new Quaternion(-0.16026007f,0.81749445f,0.17940032f,0.52329251f)),
            new Pose(24, new Quaternion(-0.24586818f,0.74735167f,0.41718060f,0.45494468f), new Quaternion(0.36925218f,0.24597752f,-0.04511998f,0.89504865f), new Quaternion(-0.16836912f,0.80934266f,0.17229743f,0.53565837f)),
            new Pose(25, new Quaternion(-0.24948188f,0.77167982f,0.40676899f,0.42048549f), new Quaternion(0.36580325f,0.24832597f,-0.04388211f,0.89587754f), new Quaternion(-0.17500766f,0.79812700f,0.16240343f,0.55316430f)),
            new Pose(26, new Quaternion(-0.24802569f,0.79050986f,0.40476803f,0.38696286f), new Quaternion(0.37546039f,0.24924474f,-0.04420645f,0.89160100f), new Quaternion(-0.17253664f,0.78549907f,0.15203446f,0.57455012f)),
            new Pose(27, new Quaternion(-0.24335156f,0.80550199f,0.40480107f,0.35788638f), new Quaternion(0.38724974f,0.24888856f,-0.04516628f,0.88659581f), new Quaternion(-0.16701577f,0.77286273f,0.14552131f,0.59465324f)),
            new Pose(28, new Quaternion(-0.23824482f,0.81824500f,0.40083458f,0.33622339f), new Quaternion(0.38743687f,0.24962529f,-0.04485597f,0.88632264f), new Quaternion(-0.16732282f,0.76061604f,0.14354669f,0.61062318f)),
            new Pose(29, new Quaternion(-0.23478962f,0.82992577f,0.39079874f,0.32151735f), new Quaternion(0.36911705f,0.25294060f,-0.04221184f,0.89330388f), new Quaternion(-0.17587818f,0.74827523f,0.14409927f,0.62320658f)),
            new Pose(30, new Quaternion(-0.23571822f,0.84149804f,0.37490387f,0.30945929f), new Quaternion(0.33889021f,0.25841900f,-0.03787850f,0.90384638f), new Quaternion(-0.18868235f,0.73528002f,0.14455328f,0.63471774f)),
            new Pose(31, new Quaternion(-0.23909196f,0.85276087f,0.35962493f,0.29377516f), new Quaternion(0.30713641f,0.26426046f,-0.03337273f,0.91363007f), new Quaternion(-0.20222210f,0.72099043f,0.14358276f,0.64704174f)),
            new Pose(32, new Quaternion(-0.24053780f,0.86334613f,0.35342275f,0.26808092f), new Quaternion(0.28902158f,0.26882887f,-0.03045943f,0.91829722f), new Quaternion(-0.21191238f,0.70599003f,0.14144951f,0.66080500f)),
            new Pose(33, new Quaternion(-0.23055783f,0.87351376f,0.36132329f,0.23078620f), new Quaternion(0.29921779f,0.27042751f,-0.03071390f,0.91454597f), new Quaternion(-0.21403393f,0.69220903f,0.13839974f,0.67519008f)),
            new Pose(34, new Quaternion(-0.21594392f,0.88186186f,0.37184222f,0.19344571f), new Quaternion(0.30687702f,0.26972796f,-0.03149973f,0.91218479f), new Quaternion(-0.21498733f,0.67800792f,0.13678858f,0.68947414f)),
            new Pose(35, new Quaternion(-0.20519187f,0.88881110f,0.37709456f,0.16034594f), new Quaternion(0.30923459f,0.26958245f,-0.03171764f,0.91142376f), new Quaternion(-0.21430100f,0.66315897f,0.13841940f,0.70365853f)),
        };
        // Only the buffered step cut runs this track. Carry the grip
        // outside the far sleeve before the chest turns, keeping the elbow
        // flexed. The first key is a reach target from the actual last grip.
        // Carry the second cut across the waist rather than lifting through the first arc again.
        static readonly Pose[] passSleeve =
        {
            new Pose(0, new Quaternion(-0.40929630f,0.56315957f,0.52187721f,0.49292191f), new Quaternion(0.48962427f,0.17885263f,-0.08823498f,0.84881941f), new Quaternion(-0.16914442f,0.76768241f,0.19254855f,0.58734907f)),
            new Pose(1, new Quaternion(-0.44081520f,0.65897001f,0.48338848f,0.37118198f), new Quaternion(0.41808455f,0.15958892f,-0.08889877f,0.88985038f), new Quaternion(-0.20167419f,0.67221792f,0.17691384f,0.69003774f)),
            new Pose(2, new Quaternion(-0.44518538f,0.76571814f,0.40683429f,0.22354323f), new Quaternion(0.36973073f,0.13983375f,-0.09274602f,0.91386207f), new Quaternion(-0.23383493f,0.54546914f,0.10968861f,0.79734124f)),
            new Pose(3, new Quaternion(-0.40760592f,0.84976489f,0.32807915f,0.06419590f), new Quaternion(0.35791544f,0.11338781f,-0.10916531f,0.92039268f), new Quaternion(-0.25178933f,0.40427113f,0.02870369f,0.87883052f)),
            new Pose(4, new Quaternion(-0.41649085f,0.87932610f,0.21536873f,-0.08329040f), new Quaternion(0.26597527f,0.06985990f,-0.10250966f,0.95596471f), new Quaternion(-0.23431214f,0.26007645f,-0.07501740f,0.93371861f)),
            new Pose(5, new Quaternion(-0.41223034f,0.86695114f,0.13179926f,-0.24716559f), new Quaternion(0.23073409f,0.02582447f,-0.10191544f,0.96732007f), new Quaternion(-0.18117373f,0.11475774f,-0.17581415f,0.96077892f)),
            new Pose(6, new Quaternion(-0.38180707f,0.83109251f,0.08784145f,-0.39470557f), new Quaternion(0.26525202f,-0.00769350f,-0.11982924f,0.95667295f), new Quaternion(-0.12871673f,-0.02102177f,-0.22117469f,0.96647392f)),
            new Pose(7, new Quaternion(-0.34747695f,0.79273501f,0.08976597f,-0.49272004f), new Quaternion(0.33375289f,-0.02490348f,-0.14764595f,0.93069302f), new Quaternion(-0.10193074f,-0.11544966f,-0.19117225f,0.96939913f)),
            new Pose(8, new Quaternion(-0.32275497f,0.76851015f,0.10862157f,-0.54168508f), new Quaternion(0.38082814f,-0.03791400f,-0.17567522f,0.90701195f), new Quaternion(-0.10434835f,-0.16639361f,-0.10980831f,0.97435452f)),
            new Pose(9, new Quaternion(0.31329032f,-0.75405362f,-0.09298921f,0.56974146f), new Quaternion(0.34858238f,-0.07210300f,-0.17627847f,0.91772402f), new Quaternion(-0.09194497f,-0.19321686f,-0.04982582f,0.97556689f)),
            new Pose(10, new Quaternion(0.31544162f,-0.73551358f,-0.05615821f,0.59696115f), new Quaternion(0.27005505f,-0.12347282f,-0.15465269f,0.94228832f), new Quaternion(-0.06984045f,-0.20652059f,-0.03389838f,0.97535760f)),
            new Pose(11, new Quaternion(0.29577734f,-0.72681409f,-0.04610824f,0.61816752f), new Quaternion(0.25262564f,-0.17057557f,-0.16177322f,0.93857002f), new Quaternion(-0.09506162f,-0.19869158f,-0.01293314f,0.97535516f)),
            new Pose(12, new Quaternion(-0.28222866f,0.71681626f,0.03703873f,-0.63651360f), new Quaternion(0.21891225f,-0.21906790f,-0.15603168f,0.93794499f), new Quaternion(-0.11418669f,-0.17840966f,-0.02017735f,0.97709993f)),
            new Pose(13, new Quaternion(-0.30556850f,0.69250739f,0.00927704f,-0.65343351f), new Quaternion(0.19709937f,-0.22561062f,-0.14205880f,0.94343573f), new Quaternion(-0.12374529f,-0.22053688f,-0.08375986f,0.96386455f)),
            new Pose(14, new Quaternion(-0.28464160f,0.71333729f,0.04749536f,-0.63864956f), new Quaternion(0.26696939f,-0.18566976f,-0.17762857f,0.92881762f), new Quaternion(-0.15621302f,-0.22315035f,-0.07841991f,0.95898474f)),
            new Pose(15, new Quaternion(-0.23966514f,0.75003900f,0.11881080f,-0.60488521f), new Quaternion(0.38084340f,-0.13881316f,-0.23113062f,0.88445907f), new Quaternion(-0.20936483f,-0.19789950f,-0.02999515f,0.95713241f)),
        };

        internal static Pose LinkStepCut(Pose from, int age)
        {
            if (age <= 0) return from.Blend(passSleeve[0], .8f);
            return age < passSleeve.Length ? passSleeve[age] : Sample(MoveId.Cross, age, 0f, 0f, 0f);
        }

        static readonly Pose[] jab =
        {
            // Let the shoulder lead before extending the elbow.
            new Pose(0, new Quaternion(-0.18736030f,0.89351080f,0.40729629f,-0.02538312f), new Quaternion(0.39700146f,0.23435227f,-0.05232682f,0.88585030f), new Quaternion(-0.13575324f,0.49141782f,0.17257113f,0.84279226f)),
            new Pose(1, new Quaternion(-0.21726572f,0.91462339f,0.33196126f,-0.07785483f), new Quaternion(0.40274060f,0.24151380f,-0.04948414f,0.88148875f), new Quaternion(-0.12527608f,0.42856086f,0.14166567f,0.88350004f)),
            new Pose(2, new Quaternion(-0.23250735f,0.92230058f,0.29000479f,-0.10582623f), new Quaternion(0.40581237f,0.24535892f,-0.04795117f,0.87909954f), new Quaternion(-0.11928358f,0.39350274f,0.12461929f,0.90299338f)),
            new Pose(3, new Quaternion(-0.23533610f,0.92597848f,0.27204946f,-0.11476002f), new Quaternion(0.40117799f,0.24268897f,-0.04888469f,0.88191188f), new Quaternion(-0.07468693f,0.38315777f,0.10518018f,0.91463059f)),
            new Pose(4, new Quaternion(-0.23101376f,0.92181934f,0.29408186f,-0.10196862f), new Quaternion(0.38743209f,0.23594053f,-0.05087950f,0.88974138f), new Quaternion(-0.00605106f,0.41052427f,0.09159982f,0.90721700f)),
            new Pose(5, new Quaternion(-0.24098362f,0.90143708f,0.35439585f,-0.06116910f), new Quaternion(0.35825026f,0.24147359f,-0.04605268f,0.90068108f), new Quaternion(0.05139074f,0.47757398f,0.08857789f,0.87260303f)),
            new Pose(6, new Quaternion(-0.28339174f,0.86369506f,0.41648436f,-0.01614746f), new Quaternion(0.30875867f,0.25650230f,-0.03614313f,0.91518759f), new Quaternion(0.04378237f,0.55458877f,0.12199906f,0.82196753f)),
            new Pose(7, new Quaternion(-0.33533350f,0.84072696f,0.42508468f,0.00571272f), new Quaternion(0.25764655f,0.26065972f,-0.03015337f,0.92992771f), new Quaternion(-0.02636903f,0.58648519f,0.17163158f,0.79112730f)),
            new Pose(8, new Quaternion(-0.34341098f,0.84162072f,0.41667028f,0.01137276f), new Quaternion(0.22227584f,0.26220138f,-0.02621770f,0.93869938f), new Quaternion(-0.08827509f,0.58206629f,0.20341051f,0.78232379f)),
            new Pose(9, new Quaternion(-0.303924f,0.853664f,0.422736f,0.013519f), new Quaternion(0.212135f,0.265696f,-0.024364f,0.940112f), new Quaternion(-0.124262f,0.576355f,0.218588f,0.777556f)),
            new Pose(10, new Quaternion(-0.210815f,0.885197f,0.414673f,0.00547f), new Quaternion(0.216571f,0.263663f,-0.025286f,0.939649f), new Quaternion(-0.126848f,0.580656f,0.197388f,0.779607f)),
            new Pose(11, new Quaternion(-0.149846f,0.905178f,0.396735f,0.028297f), new Quaternion(0.255895f,0.253867f,-0.031873f,0.93223f), new Quaternion(-0.124771f,0.57605f,0.188929f,0.785433f)),
            new Pose(12, new Quaternion(-0.128305f,0.897144f,0.409573f,0.104503f), new Quaternion(0.311579f,0.25809f,-0.03584f,0.913796f), new Quaternion(-0.123743f,0.577995f,0.205175f,0.780072f)),
            new Pose(13, new Quaternion(-0.121374f,0.885339f,0.411068f,0.180187f), new Quaternion(0.367807f,0.251883f,-0.04256f,0.894126f), new Quaternion(-0.118452f,0.57243f,0.212568f,0.783012f)),
            new Pose(14, new Quaternion(-0.118319f,0.880948f,0.393147f,0.2353f), new Quaternion(0.40278f,0.244468f,-0.048172f,0.880729f), new Quaternion(-0.114592f,0.563297f,0.210818f,0.790645f)),
            new Pose(15, new Quaternion(-0.119374f,0.871474f,0.378322f,0.288365f), new Quaternion(0.434876f,0.239169f,-0.052654f,0.866549f), new Quaternion(-0.109846f,0.555739f,0.207226f,0.797587f)),
            new Pose(16, new Quaternion(-0.131413f,0.870617f,0.357719f,0.311116f), new Quaternion(0.427645f,0.236379f,-0.053623f,0.870844f), new Quaternion(-0.107285f,0.5454f,0.20561f,0.805452f)),
            new Pose(17, new Quaternion(-0.142836f,0.8686f,0.340149f,0.330803f), new Quaternion(0.417731f,0.235813f,-0.053245f,0.875818f), new Quaternion(-0.104581f,0.537231f,0.203188f,0.811887f)),
            new Pose(18, new Quaternion(-0.153324f,0.865928f,0.324669f,0.348211f), new Quaternion(0.405724f,0.236842f,-0.051903f,0.881249f), new Quaternion(-0.101993f,0.53068f,0.200427f,0.817194f)),
            new Pose(19, new Quaternion(-0.16352f,0.865903f,0.306197f,0.360162f), new Quaternion(0.384734f,0.238041f,-0.049683f,0.89042f), new Quaternion(-0.099585f,0.523933f,0.198033f,0.822411f)),
            new Pose(21, new Quaternion(-0.178342f,0.870272f,0.288023f,0.357581f), new Quaternion(0.301318f,0.245055f,-0.039286f,0.920658f), new Quaternion(-0.101907f,0.524192f,0.194445f,0.822817f)),
            new Pose(24, new Quaternion(-0.189981f,0.880576f,0.27286f,0.337701f), new Quaternion(0.236271f,0.238658f,-0.033654f,0.941321f), new Quaternion(-0.105587f,0.524582f,0.188754f,0.82343f)),
            new Pose(27, new Quaternion(-0.198448f,0.887722f,0.285216f,0.302027f), new Quaternion(0.231096f,0.238494f,-0.033036f,0.942668f), new Quaternion(-0.113593f,0.525345f,0.176357f,0.824626f)),
            new Pose(30, new Quaternion(-0.204594f,0.900092f,0.30269f,0.23739f), new Quaternion(0.231009f,0.236029f,-0.03364f,0.943289f), new Quaternion(-0.12211f,0.526026f,0.16314f,0.825695f)),
            new Pose(33, new Quaternion(-0.210703f,0.909915f,0.325316f,0.147746f), new Quaternion(0.231034f,0.236731f,-0.033468f,0.943113f), new Quaternion(-0.126858f,0.526347f,0.155758f,0.826199f)),
            new Pose(35, new Quaternion(-0.214434f,0.909809f,0.343895f,0.089457f), new Quaternion(0.231315f,0.244882f,-0.031468f,0.941029f), new Quaternion(-0.126539f,0.526327f,0.156254f,0.826167f)),
        };
        // Hang the point overhead, fall into contact and circle back from the extended low hand.
        static readonly Pose[] heavy =
        {
            new Pose(0, new Quaternion(-0.21212888f,0.89730551f,0.36171380f,-0.13786692f), new Quaternion(0.25797275f,0.26159877f,-0.03136312f,0.92953348f), new Quaternion(-0.15482905f,0.34277888f,0.11336924f,0.91960753f)),
            new Pose(1, new Quaternion(-0.21648902f,0.89349709f,0.37890758f,-0.10594578f), new Quaternion(0.33129606f,0.25629396f,-0.04111735f,0.90711945f), new Quaternion(-0.12716030f,0.41788624f,0.12138268f,0.89132911f)),
            new Pose(2, new Quaternion(-0.27915127f,0.85206303f,0.43179271f,-0.09807252f), new Quaternion(0.38534432f,0.25533465f,-0.04644972f,0.88552606f), new Quaternion(-0.13971520f,0.50260386f,0.14695121f,0.84040131f)),
            new Pose(3, new Quaternion(-0.36119593f,0.81017676f,0.44620415f,-0.11854527f), new Quaternion(0.44196215f,0.25464698f,-0.04922485f,0.85872073f), new Quaternion(-0.18130512f,0.58548112f,0.16281414f,0.77319588f)),
            new Pose(4, new Quaternion(-0.40149431f,0.82015999f,0.36721715f,-0.17689393f), new Quaternion(0.53125491f,0.24140430f,-0.05629383f,0.81013776f), new Quaternion(-0.19468166f,0.63895269f,0.14686790f,0.72956722f)),
            new Pose(5, new Quaternion(-0.37755065f,0.84257028f,0.31636498f,-0.21781649f), new Quaternion(0.61999510f,0.21642342f,-0.06899211f,0.75100404f), new Quaternion(-0.15148361f,0.63831670f,0.11689190f,0.74561437f)),
            new Pose(6, new Quaternion(-0.33943186f,0.86049598f,0.30874047f,-0.22138653f), new Quaternion(0.66574045f,0.20166187f,-0.07665522f,0.71431514f), new Quaternion(-0.09991144f,0.60580576f,0.08407232f,0.78482414f)),
            new Pose(7, new Quaternion(-0.35853897f,0.84534303f,0.33059926f,-0.21805754f), new Quaternion(0.70643437f,0.19914532f,-0.07302158f,0.67524771f), new Quaternion(-0.06196152f,0.58880881f,0.09063513f,0.80078101f)),
            new Pose(8, new Quaternion(-0.34605650f,0.85639670f,0.31678998f,-0.21557761f), new Quaternion(0.70218746f,0.18584908f,-0.08727170f,0.68174521f), new Quaternion(-0.04482914f,0.53752119f,0.10005436f,0.83609237f)),
            new Pose(9, new Quaternion(-0.33934412f,0.86002914f,0.30150657f,-0.23300052f), new Quaternion(0.70274383f,0.16405360f,-0.10927180f,0.68359140f), new Quaternion(-0.05729904f,0.50320641f,0.11669393f,0.85433170f)),
            new Pose(10, new Quaternion(-0.38983432f,0.83199727f,0.29902185f,-0.25767359f), new Quaternion(0.71095767f,0.15795275f,-0.11481700f,0.67557914f), new Quaternion(-0.09578501f,0.50416178f,0.13638036f,0.84737626f)),
            new Pose(11, new Quaternion(-0.43796057f,0.80560253f,0.28946844f,-0.27459628f), new Quaternion(0.71794611f,0.15568784f,-0.11655395f,0.66837853f), new Quaternion(-0.14094679f,0.50691514f,0.13864265f,0.83901684f)),
            new Pose(12, new Quaternion(-0.46307907f,0.79482485f,0.27418342f,-0.28041878f), new Quaternion(0.72508002f,0.15181677f,-0.11999276f,0.66091783f), new Quaternion(-0.17519208f,0.49979837f,0.13044563f,0.83814871f)),
            new Pose(13, new Quaternion(-0.46328062f,0.79753462f,0.26174423f,-0.28425262f), new Quaternion(0.72795351f,0.14857220f,-0.12322510f,0.65789480f), new Quaternion(-0.19420320f,0.49126252f,0.11915333f,0.84068349f)),
            new Pose(14, new Quaternion(-0.44223092f,0.80927978f,0.25912694f,-0.28696912f), new Quaternion(0.72722946f,0.14601175f,-0.12607752f,0.65872782f), new Quaternion(-0.19955996f,0.48632118f,0.10994971f,0.84355118f)),
            new Pose(15, new Quaternion(-0.40571960f,0.82156845f,0.27359839f,-0.29250780f), new Quaternion(0.72896738f,0.14558926f,-0.12638240f,0.65683926f), new Quaternion(-0.19905040f,0.48913779f,0.10238240f,0.84299526f)),
            new Pose(16, new Quaternion(-0.35542552f,0.83568959f,0.29749683f,-0.29460352f), new Quaternion(0.72501444f,0.14594573f,-0.12656805f,0.66108580f), new Quaternion(-0.19874391f,0.50004122f,0.08834709f,0.83824485f)),
            new Pose(17, new Quaternion(-0.30048075f,0.85231167f,0.31791345f,-0.28671794f), new Quaternion(0.69354371f,0.14535478f,-0.12933887f,0.69364297f), new Quaternion(-0.19547292f,0.51883956f,0.06354929f,0.82979355f)),
            new Pose(18, new Quaternion(-0.24859226f,0.87485693f,0.32220600f,-0.26269855f), new Quaternion(0.62666749f,0.14679142f,-0.12702856f,0.75472106f), new Quaternion(-0.18206967f,0.53943439f,0.04660561f,0.82078566f)),
            new Pose(19, new Quaternion(-0.19996054f,0.90333731f,0.30389333f,-0.22725828f), new Quaternion(0.53590176f,0.15531177f,-0.11248306f,0.82221355f), new Quaternion(-0.15964850f,0.55058992f,0.04424347f,0.81817212f)),
            new Pose(20, new Quaternion(-0.15887431f,0.93113175f,0.27132412f,-0.18475889f), new Quaternion(0.43654889f,0.17414271f,-0.08839712f,0.87822852f), new Quaternion(-0.14392908f,0.55122963f,0.04633168f,0.82053866f)),
            new Pose(21, new Quaternion(-0.13240194f,0.95486181f,0.23334607f,-0.12750789f), new Quaternion(0.35191156f,0.20058913f,-0.06453245f,0.91200757f), new Quaternion(-0.15858050f,0.55468229f,0.04002870f,0.81582932f)),
            new Pose(22, new Quaternion(-0.11461674f,0.96123580f,0.24389208f,-0.05835570f), new Quaternion(0.32427141f,0.21117357f,-0.05680235f,0.92034084f), new Quaternion(-0.20323748f,0.56906315f,-0.00878905f,0.79673359f)),
            new Pose(23, new Quaternion(-0.05641600f,0.93917795f,0.33876473f,0.00069187f), new Quaternion(0.17912537f,0.17174270f,-0.04180093f,0.96781777f), new Quaternion(-0.16370319f,0.57784050f,-0.16272413f,0.78282979f)),
            new Pose(24, new Quaternion(-0.07493211f,0.91905037f,0.37854203f,0.08023416f), new Quaternion(0.19484805f,0.16993301f,-0.04516483f,0.96494412f), new Quaternion(-0.11825718f,0.56431270f,-0.10982083f,0.80963313f)),
            new Pose(25, new Quaternion(-0.09236171f,0.87561881f,0.44651248f,0.15933491f), new Quaternion(0.28003901f,0.18404727f,-0.05783746f,0.94040395f), new Quaternion(-0.07413960f,0.53133399f,0.03621241f,0.84313473f)),
            new Pose(26, new Quaternion(-0.09930178f,0.83516224f,0.49574463f,0.21651896f), new Quaternion(0.38482379f,0.20326605f,-0.06651327f,0.89786945f), new Quaternion(-0.05325355f,0.50371281f,0.16285123f,0.84670948f)),
            new Pose(27, new Quaternion(-0.11499404f,0.80727824f,0.52126727f,0.25171143f), new Quaternion(0.45466934f,0.20958696f,-0.07044571f,0.86277836f), new Quaternion(-0.05378031f,0.49128560f,0.22695406f,0.83918889f)),
            new Pose(28, new Quaternion(-0.12735095f,0.79699665f,0.52159820f,0.27661054f), new Quaternion(0.48840057f,0.20383971f,-0.07589133f,0.84507678f), new Quaternion(-0.07059208f,0.49402503f,0.23177236f,0.83500755f)),
            new Pose(29, new Quaternion(-0.13349090f,0.80742515f,0.49509895f,0.29175647f), new Quaternion(0.48800248f,0.20052751f,-0.07741972f,0.84596009f), new Quaternion(-0.08636802f,0.49972519f,0.21613279f,0.83432722f)),
            new Pose(30, new Quaternion(-0.13488193f,0.82513525f,0.45845629f,0.30129142f), new Quaternion(0.46334584f,0.20338147f,-0.07354165f,0.85938247f), new Quaternion(-0.09467404f,0.50561002f,0.20104820f,0.83365158f)),
            new Pose(31, new Quaternion(-0.13474734f,0.83586232f,0.43422528f,0.30761297f), new Quaternion(0.42996803f,0.21166953f,-0.06608049f,0.87518962f), new Quaternion(-0.09623647f,0.51046957f,0.19572655f,0.83177550f)),
            new Pose(32, new Quaternion(-0.14181811f,0.84699804f,0.39912150f,0.32122262f), new Quaternion(0.35618348f,0.22547799f,-0.05226372f,0.90529637f), new Quaternion(-0.10805209f,0.51928168f,0.18963050f,0.82626361f)),
            new Pose(33, new Quaternion(-0.14730093f,0.85306831f,0.37219628f,0.33473396f), new Quaternion(0.28438805f,0.23804861f,-0.03968332f,0.92783702f), new Quaternion(-0.12533129f,0.52972787f,0.18408715f,0.81840844f)),
            new Pose(34, new Quaternion(-0.15077508f,0.85424814f,0.35584238f,0.34771137f), new Quaternion(0.22486635f,0.24873779f,-0.02974954f,0.94163666f), new Quaternion(-0.14673734f,0.54039476f,0.17812924f,0.80914253f)),
            new Pose(35, new Quaternion(-0.14704527f,0.85186064f,0.35300454f,0.35790912f), new Quaternion(0.19140129f,0.25727584f,-0.02395162f,0.94689018f), new Quaternion(-0.16549477f,0.54873030f,0.17026027f,0.80157219f)),
            new Pose(36, new Quaternion(-0.13781698f,0.84809598f,0.36006552f,0.36344534f), new Quaternion(0.18270977f,0.26314686f,-0.02180154f,0.94704570f), new Quaternion(-0.18001603f,0.55422659f,0.16019692f,0.79672082f)),
            new Pose(37, new Quaternion(-0.12862161f,0.84497119f,0.37146641f,0.36261946f), new Quaternion(0.18453535f,0.26440918f,-0.02174000f,0.94634130f), new Quaternion(-0.18759059f,0.55700793f,0.15311869f,0.79442218f)),
            new Pose(38, new Quaternion(-0.11992072f,0.84325642f,0.37941054f,0.36136583f), new Quaternion(0.18606159f,0.26558645f,-0.02167082f,0.94571417f), new Quaternion(-0.19094741f,0.55874775f,0.14909411f,0.79316517f)),
            new Pose(39, new Quaternion(-0.11260486f,0.84243939f,0.38529627f,0.35939227f), new Quaternion(0.18714787f,0.26624821f,-0.02166521f,0.94531380f), new Quaternion(-0.19267798f,0.55952362f,0.14711159f,0.79256968f)),
            new Pose(40, new Quaternion(-0.10794216f,0.84347357f,0.38727598f,0.35625574f), new Quaternion(0.18771682f,0.26636691f,-0.02169967f,0.94516675f), new Quaternion(-0.19410154f,0.55996849f,0.14543100f,0.79221821f)),
            new Pose(41, new Quaternion(-0.10768784f,0.84479106f,0.39051726f,0.34961073f), new Quaternion(0.18796113f,0.26641223f,-0.02171622f,0.94510504f), new Quaternion(-0.19347925f,0.55974055f,0.14594663f,0.79243667f)),
            new Pose(42, new Quaternion(-0.10954561f,0.84762651f,0.39211699f,0.34025478f), new Quaternion(0.18775389f,0.26625323f,-0.02172859f,0.94519075f), new Quaternion(-0.19320851f,0.55951504f,0.14637838f,0.79258234f)),
            new Pose(43, new Quaternion(-0.11306369f,0.85138997f,0.39304237f,0.32843479f), new Quaternion(0.18758647f,0.26576325f,-0.02180853f,0.94536003f), new Quaternion(-0.19270546f,0.55894562f,0.14724618f,0.79294575f)),
            new Pose(44, new Quaternion(-0.11844064f,0.85532827f,0.39437037f,0.31441594f), new Quaternion(0.18756041f,0.26526106f,-0.02190786f,0.94550394f), new Quaternion(-0.19122092f,0.55820854f,0.14924961f,0.79344964f)),
            new Pose(45, new Quaternion(-0.12544349f,0.85915811f,0.39609808f,0.29869312f), new Quaternion(0.18771777f,0.26468491f,-0.02204010f,0.94563110f), new Quaternion(-0.18800392f,0.55684858f,0.15319464f,0.79442154f)),
            new Pose(46, new Quaternion(-0.13154078f,0.86264141f,0.39845358f,0.28245630f), new Quaternion(0.18767485f,0.26420000f,-0.02213275f,0.94577304f), new Quaternion(-0.18071376f,0.55523273f,0.15628676f,0.79663894f)),
            new Pose(47, new Quaternion(-0.13461466f,0.86543568f,0.40231743f,0.26653455f), new Quaternion(0.18707421f,0.26407941f,-0.02209197f,0.94592666f), new Quaternion(-0.16642914f,0.55381974f,0.15650345f,0.80068203f)),
            new Pose(48, new Quaternion(-0.13553157f,0.86770416f,0.40824995f,0.24910373f), new Quaternion(0.18572724f,0.26429628f,-0.02190439f,0.94613586f), new Quaternion(-0.14462848f,0.55050199f,0.15470303f,0.80752531f)),
            new Pose(49, new Quaternion(-0.13606759f,0.86931401f,0.41668346f,0.22837175f), new Quaternion(0.18379145f,0.26468062f,-0.02161938f,0.94641295f), new Quaternion(-0.11571589f,0.54334250f,0.15278672f,0.81734019f)),
            new Pose(50, new Quaternion(-0.13572362f,0.87137390f,0.42489990f,0.20432009f), new Quaternion(0.18344839f,0.26496183f,-0.02152728f,0.94640292f), new Quaternion(-0.08342845f,0.53268417f,0.14921996f,0.82886710f)),
            new Pose(51, new Quaternion(-0.13457228f,0.87157217f,0.43777567f,0.17494205f), new Quaternion(0.19679987f,0.26280950f,-0.02339950f,0.94427403f), new Quaternion(-0.05111822f,0.52031604f,0.14412066f,0.84017104f)),
            new Pose(52, new Quaternion(-0.13261343f,0.86800977f,0.45774378f,0.13943943f), new Quaternion(0.22914457f,0.25630186f,-0.02838066f,0.93861422f), new Quaternion(-0.02096122f,0.50768395f,0.13877960f,0.85003404f)),
            new Pose(53, new Quaternion(-0.12871019f,0.86190048f,0.48012555f,0.10020329f), new Quaternion(0.27738048f,0.24533290f,-0.03665519f,0.92818545f), new Quaternion(0.00533275f,0.49562760f,0.13419247f,0.85808929f)),
            new Pose(54, new Quaternion(-0.12237857f,0.85444444f,0.50115867f,0.06154814f), new Quaternion(0.33657812f,0.23102698f,-0.04797692f,0.91161391f), new Quaternion(0.02701004f,0.48474172f,0.13282138f,0.86409166f)),
            new Pose(55, new Quaternion(-0.11457831f,0.84828713f,0.51619338f,0.02872537f), new Quaternion(0.39679774f,0.21510299f,-0.06107246f,0.89025413f), new Quaternion(0.04229343f,0.47574802f,0.13507181f,0.86811906f)),
            new Pose(56, new Quaternion(-0.10838095f,0.84514026f,0.52341446f,0.00536731f), new Quaternion(0.44664714f,0.20038701f,-0.07351391f,0.86887691f), new Quaternion(0.04917895f,0.47003132f,0.13927019f,0.87020446f)),
            new Pose(57, new Quaternion(-0.10670887f,0.84636047f,0.52175745f,-0.00750542f), new Quaternion(0.47607536f,0.18992583f,-0.08227574f,0.85469944f), new Quaternion(0.04697979f,0.46881562f,0.14219007f,0.87050951f)),
            new Pose(58, new Quaternion(-0.11095815f,0.85259478f,0.51056048f,-0.00992087f), new Quaternion(0.48016362f,0.18560807f,-0.08517262f,0.85307571f), new Quaternion(0.03649481f,0.47245125f,0.14151830f,0.86915506f)),
            new Pose(59, new Quaternion(-0.12053278f,0.86350248f,0.48972459f,-0.00226985f), new Quaternion(0.45966657f,0.18749515f,-0.08181695f,0.86420958f), new Quaternion(0.01918492f,0.48010137f,0.13758369f,0.86614395f)),
            new Pose(60, new Quaternion(-0.13454624f,0.87691939f,0.46120117f,0.01425395f), new Quaternion(0.42001195f,0.19468256f,-0.07333839f,0.88335165f), new Quaternion(-0.00421593f,0.49056140f,0.13362924f,0.86108941f)),
            new Pose(61, new Quaternion(-0.15193809f,0.89023807f,0.42780103f,0.03711163f), new Quaternion(0.36824300f,0.20555929f,-0.06182855f,0.90461025f), new Quaternion(-0.03364483f,0.50227513f,0.13291249f,0.85376929f)),
            new Pose(62, new Quaternion(-0.17177623f,0.90103225f,0.39337752f,0.06235334f), new Quaternion(0.31242102f,0.21791784f,-0.04977923f,0.92326970f), new Quaternion(-0.06850602f,0.51346277f,0.13671340f,0.84437690f)),
            new Pose(63, new Quaternion(-0.19220547f,0.90771624f,0.36337362f,0.08407075f), new Quaternion(0.26237075f,0.22907760f,-0.03962654f,0.93654406f), new Quaternion(-0.10458140f,0.52209743f,0.14384408f,0.83413781f)),
            new Pose(64, new Quaternion(-0.20805296f,0.91029781f,0.34551093f,0.09324198f), new Quaternion(0.23102566f,0.23650828f,-0.03352291f,0.94316870f), new Quaternion(-0.13038650f,0.52655896f,0.15026689f,0.82653184f)),
            new Pose(65, new Quaternion(-0.21204395f,0.90992881f,0.34745693f,0.07962798f), new Quaternion(0.23110539f,0.23877720f,-0.03296711f,0.94259690f), new Quaternion(-0.13051960f,0.52656592f,0.15005809f,0.82654434f)),
        };
        // Grounded rise from low ready. The chest sinks over nine ticks.
        // Let the point rise as the elbow folds, dip past the belt, then
        // drive up. Keep the hand ahead of the chest in both camera views.
        // Carry the pommel outside the belt. Spread the wrist turn
        // from 5 to 8 across the forearm so the glove clears the cuff.
        // Rejoin the strike at age 14, before the first active frame.
        // Return to the shared follow-through at age 22.
        // Sink into the planted leg first. Raise the point from underneath the guard.
        static readonly Pose[] lowRise =
        {
            new Pose(0, new Quaternion(-0.11266692f,0.88186638f,0.44825668f,-0.09318693f), new Quaternion(0.42972402f,0.22695955f,-0.05920706f,0.87196396f), new Quaternion(-0.16079797f,0.50299894f,0.16267617f,0.83347018f)),
            new Pose(1, new Quaternion(-0.12041495f,0.87531666f,0.46612782f,-0.04523098f), new Quaternion(0.44327619f,0.21564645f,-0.06526025f,0.86760817f), new Quaternion(-0.08493643f,0.61967784f,0.13710166f,0.76810696f)),
            new Pose(2, new Quaternion(-0.13370993f,0.87024830f,0.47404216f,0.00857820f), new Quaternion(0.42536479f,0.20824709f,-0.06731521f,0.87816092f), new Quaternion(-0.03019590f,0.71777604f,0.11169979f,0.68659225f)),
            new Pose(3, new Quaternion(-0.12975875f,0.82835071f,0.54139530f,0.06236106f), new Quaternion(0.48298654f,0.20906624f,-0.07192010f,0.84725604f), new Quaternion(-0.00427001f,0.79963453f,0.15268215f,0.58073621f)),
            new Pose(4, new Quaternion(-0.12004648f,0.77519519f,0.60802464f,0.12234093f), new Quaternion(0.52228650f,0.20111284f,-0.07747616f,0.82508659f), new Quaternion(0.00480631f,0.86272070f,0.20145359f,0.46379559f)),
            new Pose(5, new Quaternion(-0.09823489f,0.71759065f,0.65880709f,0.20343741f), new Quaternion(0.52835473f,0.19354815f,-0.08274367f,0.82251679f), new Quaternion(-0.00170445f,0.90399188f,0.25314948f,0.34454479f)),
            new Pose(6, new Quaternion(-0.06532222f,0.69832943f,0.66587125f,0.25433148f), new Quaternion(0.54044952f,0.22866574f,-0.06166821f,0.80735576f), new Quaternion(0.00658137f,0.90953101f,0.25270992f,0.32992079f)),
            new Pose(7, new Quaternion(-0.05810486f,0.69499335f,0.67973164f,0.22709684f), new Quaternion(0.61510512f,0.21223064f,-0.07139175f,0.75598086f), new Quaternion(0.01440996f,0.91458279f,0.25211583f,0.31586118f)),
            new Pose(8, new Quaternion(-0.06588074f,0.61136803f,0.71520781f,0.33221477f), new Quaternion(0.66150299f,0.19018609f,-0.08714030f,0.72017332f), new Quaternion(0.02053992f,0.91964174f,0.25300403f,0.29971009f)),
            new Pose(9, new Quaternion(-0.11024888f,0.64988254f,0.70693986f,0.25638621f), new Quaternion(0.69006790f,0.18966513f,-0.08466470f,0.69330031f), new Quaternion(0.02867857f,0.88953326f,0.24940966f,0.38171055f)),
            new Pose(10, new Quaternion(-0.11639443f,0.69230471f,0.69219972f,0.16740988f), new Quaternion(0.71780974f,0.18105413f,-0.08938593f,0.66631730f), new Quaternion(-0.01797258f,0.84360652f,0.22305864f,0.48810847f)),
            new Pose(11, new Quaternion(-0.09346732f,0.73123126f,0.67173328f,0.07306918f), new Quaternion(0.71452013f,0.14569960f,-0.12731042f,0.67232780f), new Quaternion(-0.09043269f,0.78000313f,0.22067231f,0.57855058f)),
            new Pose(12, new Quaternion(-0.07653060f,0.77922958f,0.62200213f,0.00759508f), new Quaternion(0.65900396f,0.11317541f,-0.15798549f,0.72659871f), new Quaternion(-0.15022926f,0.70062324f,0.20064086f,0.66805800f)),
            new Pose(13, new Quaternion(-0.08752683f,0.83831742f,0.53729661f,-0.02958561f), new Quaternion(0.58906467f,0.11093009f,-0.15017593f,0.78622167f), new Quaternion(-0.17519850f,0.60434431f,0.18043479f,0.75598726f)),
            new Pose(14, new Quaternion(-0.10544593f,0.89789184f,0.42537787f,-0.04153392f), new Quaternion(0.51544159f,0.16057794f,-0.10440711f,0.83524478f), new Quaternion(-0.18583502f,0.49310133f,0.17862018f,0.83090990f)),
            new Pose(15, new Quaternion(-0.12659891f,0.92637636f,0.35249676f,-0.03931397f), new Quaternion(0.40018184f,0.15240831f,-0.09028201f,0.89915258f), new Quaternion(-0.20062534f,0.45701927f,0.15934527f,0.85175815f)),
            new Pose(16, new Quaternion(-0.13843298f,0.93995386f,0.30962695f,-0.03813399f), new Quaternion(0.31787588f,0.14707551f,-0.07561522f,0.93359845f), new Quaternion(-0.18472758f,0.43776956f,0.16598263f,0.86410839f)),
            new Pose(17, new Quaternion(-0.14336995f,0.94318565f,0.29757589f,-0.03597899f), new Quaternion(0.29011630f,0.14697217f,-0.06951890f,0.94307944f), new Quaternion(-0.16644037f,0.42979902f,0.18395588f,0.86817662f)),
            new Pose(18, new Quaternion(-0.16393191f,0.93996950f,0.29795384f,-0.02841098f), new Quaternion(0.31151031f,0.15654191f,-0.07091489f,0.93457318f), new Quaternion(-0.14917740f,0.43723611f,0.19798627f,0.86450687f)),
            new Pose(19, new Quaternion(-0.18906706f,0.93021427f,0.31419409f,-0.01539900f), new Quaternion(0.39112338f,0.16993096f,-0.08065344f,0.90091120f), new Quaternion(-0.12562318f,0.45387333f,0.21100026f,0.85656098f)),
            new Pose(20, new Quaternion(-0.22603687f,0.91608248f,0.33112081f,0.00769600f), new Quaternion(0.49065969f,0.17776210f,-0.09090659f,0.84816844f), new Quaternion(-0.10761327f,0.47326137f,0.21230280f,0.84815717f)),
            new Pose(21, new Quaternion(-0.27403389f,0.89128463f,0.35932785f,0.03742498f), new Quaternion(0.58072730f,0.17685434f,-0.09916869f,0.78844399f), new Quaternion(-0.09776317f,0.49051544f,0.20453267f,0.84142935f)),
        };

        internal static int RiseTicks => lowRise.Length;
        internal static Pose RiseFromReady(int age) => lowRise[age];

        // Parrying leaves the hilt at the sternum. Lead the counter
        // from there, clear the skirt and recover from the high cut.
        internal static Pose HighReply(int age) =>
            age < reply.Length ? reply[Mathf.Max(0, age)] :
            reply[reply.Length-1].Blend(ready[0], (age-reply.Length+1)/8f);

        // Standalone posture break, from an upright deflection. Carry
        // the pommel past the leading thigh, outside the skirt as weight
        // changes feet. The linked third strike keeps its own turn.
        internal static Pose BreakFromGuard(int age) => breakLift[Mathf.Max(0,age)];
        static readonly Pose[] breakLift =
        {
            new Pose(0, new Quaternion(-0.31902847f,0.85513813f,0.11570166f,-0.39188358f), new Quaternion(0.52761384f,0.08537574f,-0.15426665f,0.83098521f), new Quaternion(-0.18807961f,0.23613708f,0.04589777f,0.95223880f)),
            new Pose(1, new Quaternion(-0.25636216f,0.86939512f,0.20534794f,-0.36913791f), new Quaternion(0.54711596f,0.09859924f,-0.14653523f,0.81821131f), new Quaternion(-0.14130419f,0.28042447f,0.03127917f,0.94890298f)),
            new Pose(2, new Quaternion(-0.15132063f,0.88023711f,0.30991572f,-0.32594009f), new Quaternion(0.58218761f,0.10264012f,-0.14906190f,0.79265575f), new Quaternion(-0.06894753f,0.32207883f,0.01855623f,0.94401649f)),
            new Pose(3, new Quaternion(-0.05841575f,0.89136452f,0.37236718f,-0.25179272f), new Quaternion(0.62168106f,0.09660663f,-0.16247236f,0.76012009f), new Quaternion(-0.00520850f,0.34829138f,0.02400149f,0.93706452f)),
            new Pose(4, new Quaternion(-0.01272198f,0.88963206f,0.41350558f,-0.19340654f), new Quaternion(0.64618276f,0.09089700f,-0.17494377f,0.73727895f), new Quaternion(0.04530552f,0.36666446f,0.03438166f,0.92861321f)),
            new Pose(5, new Quaternion(-0.02753438f,0.89121558f,0.42047087f,-0.16787164f), new Quaternion(0.64980763f,0.08816826f,-0.17992130f,0.73321533f), new Quaternion(0.06519460f,0.37977657f,0.04883207f,0.92148513f)),
            new Pose(6, new Quaternion(-0.09897907f,0.88661522f,0.45179250f,0.00038183f), new Quaternion(0.66936994f,0.08366594f,-0.18751943f,0.71398905f), new Quaternion(0.10829415f,0.45638860f,-0.02815574f,0.88271687f)),
            new Pose(7, new Quaternion(-0.19191033f,0.90018754f,0.38288781f,0.07892870f), new Quaternion(0.63685003f,0.07838124f,-0.18646061f,0.74398311f), new Quaternion(0.09662841f,0.47027778f,-0.05721083f,0.87534489f)),
            new Pose(8, new Quaternion(-0.25348037f,0.91862205f,0.30216173f,0.02407333f), new Quaternion(0.56604479f,0.05270716f,-0.19012078f,0.80041823f), new Quaternion(0.04870605f,0.45130128f,-0.04547202f,0.88988043f)),
            new Pose(9, new Quaternion(-0.36355722f,0.88487211f,0.28582569f,-0.05595681f), new Quaternion(0.49698182f,0.03424004f,-0.18109329f,0.84796339f), new Quaternion(-0.01332634f,0.43848170f,-0.02289194f,0.89834969f)),
            new Pose(10, new Quaternion(-0.47259650f,0.80655782f,0.34323807f,-0.09112990f), new Quaternion(0.41113626f,0.03831890f,-0.14878920f,0.89853237f), new Quaternion(-0.02352927f,0.42893284f,0.01509023f,0.90290380f)),
            new Pose(11, new Quaternion(-0.49002229f,0.75692666f,0.42226070f,-0.09293058f), new Quaternion(0.38619379f,0.06324795f,-0.12819313f,0.91127415f), new Quaternion(-0.05241658f,0.41624743f,0.09538169f,0.90271419f)),
            new Pose(12, new Quaternion(-0.46723455f,0.71068452f,0.52548547f,0.02200920f), new Quaternion(0.33554753f,0.13615690f,-0.08359782f,0.92837522f), new Quaternion(-0.04276590f,0.44387081f,0.15479395f,0.88158301f)),
            new Pose(13, new Quaternion(-0.41485466f,0.65382670f,0.61803455f,0.13579235f), new Quaternion(0.27959366f,0.20544637f,-0.04910597f,0.93659371f), new Quaternion(-0.02183222f,0.47013582f,0.22076120f,0.85426001f)),
            new Pose(14, new Quaternion(-0.33346831f,0.59948010f,0.68507089f,0.24515378f), new Quaternion(0.26280885f,0.25910613f,-0.03109429f,0.92888571f), new Quaternion(-0.02858259f,0.51055418f,0.25335545f,0.82117506f)),
        };

        static readonly Pose[] reply =
        {
            new Pose(0, new Quaternion(-0.31884531f,0.86073171f,0.07277584f,-0.39010545f), new Quaternion(0.54450551f,0.08031632f,-0.16343777f,0.81874974f), new Quaternion(-0.18498233f,0.23638557f,0.06509282f,0.95166503f)),
            new Pose(1, new Quaternion(-0.36415593f,0.83158613f,0.03474472f,-0.41790881f), new Quaternion(0.46056774f,0.06930919f,-0.14731273f,0.87256665f), new Quaternion(-0.20838431f,0.28614933f,0.03195624f,0.93470495f)),
            new Pose(2, new Quaternion(-0.34064412f,0.83709371f,0.02438834f,-0.42736508f), new Quaternion(0.42793371f,0.06409435f,-0.14014349f,0.89057535f), new Quaternion(-0.20123585f,0.32356080f,0.03711399f,0.92381551f)),
            new Pose(3, new Quaternion(-0.30218948f,0.84425309f,0.03643385f,-0.44112448f), new Quaternion(0.42063323f,0.06449949f,-0.13755465f,0.89441949f), new Quaternion(-0.17172428f,0.35686716f,0.05514770f,0.91657806f)),
            new Pose(4, new Quaternion(-0.26451017f,0.84369622f,0.06345546f,-0.46280067f), new Quaternion(0.41280186f,0.06575083f,-0.13449491f,0.89843340f), new Quaternion(-0.13503449f,0.38783966f,0.07262690f,0.90888471f)),
            new Pose(5, new Quaternion(-0.22745248f,0.84097665f,0.08732187f,-0.48311338f), new Quaternion(0.39876848f,0.06492065f,-0.13067101f,0.90536959f), new Quaternion(-0.10519253f,0.41489948f,0.08667682f,0.89959996f)),
            new Pose(6, new Quaternion(-0.18033876f,0.84756129f,0.09679379f,-0.48964146f), new Quaternion(0.38603071f,0.05760727f,-0.13032071f,0.91141550f), new Quaternion(-0.08127654f,0.43558300f,0.09252178f,0.89168453f)),
            new Pose(7, new Quaternion(-0.14962961f,0.85640359f,0.09804166f,-0.48432602f), new Quaternion(0.36279239f,0.03984893f,-0.13081044f,0.92178217f), new Quaternion(-0.06250171f,0.45729694f,0.07267693f,0.88413297f)),
            new Pose(8, new Quaternion(-0.13449977f,0.87452393f,0.09791895f,-0.45555414f), new Quaternion(0.33409631f,0.02878909f,-0.12536091f,0.93372131f), new Quaternion(-0.05669284f,0.48820939f,0.02001698f,0.87065311f)),
            new Pose(9, new Quaternion(-0.15979843f,0.89226461f,0.06706278f,-0.41693034f), new Quaternion(0.26408019f,0.03645614f,-0.09693242f,0.95892477f), new Quaternion(-0.08143304f,0.50084099f,-0.08331546f,0.85766281f)),
            new Pose(10, new Quaternion(-0.19143112f,0.90852057f,0.04117620f,-0.36911924f), new Quaternion(0.20197161f,0.05641096f,-0.06958956f,0.97528589f), new Quaternion(-0.11548915f,0.51570008f,-0.18871451f,0.82770920f)),
            new Pose(11, new Quaternion(-0.19729436f,0.92166191f,0.03905683f,-0.33179635f), new Quaternion(0.18594156f,0.07617620f,-0.05997996f,0.97776548f), new Quaternion(-0.16447821f,0.50489216f,-0.18612845f,0.82667226f)),
            new Pose(12, new Quaternion(-0.16379688f,0.89326837f,0.25489582f,-0.33206976f), new Quaternion(0.16711199f,0.02427289f,-0.06387982f,0.98356687f), new Quaternion(-0.17340638f,0.46307648f,-0.01326909f,0.86908822f)),
            new Pose(13, new Quaternion(-0.11494698f,0.92070885f,0.31352095f,-0.20195797f), new Quaternion(0.30317944f,0.09026427f,-0.09195410f,0.94418167f), new Quaternion(-0.16473918f,0.44317802f,0.14512573f,0.86913334f)),
            new Pose(14, new Quaternion(-0.10068603f,0.93231810f,0.34215633f,-0.05978570f), new Quaternion(0.42524451f,0.17174762f,-0.08531965f,0.88452836f), new Quaternion(-0.12388313f,0.42399361f,0.22426938f,0.86866889f)),
            new Pose(15, new Quaternion(-0.12068125f,0.94352324f,0.30489003f,-0.04734978f), new Quaternion(0.34710047f,0.16212812f,-0.07596647f,0.92057853f), new Quaternion(-0.14188048f,0.39863290f,0.20389653f,0.88282951f)),
            new Pose(16, new Quaternion(-0.13419833f,0.95394232f,0.24518076f,-0.10895528f), new Quaternion(0.26321646f,0.13796154f,-0.06607668f,0.95253219f), new Quaternion(-0.14784995f,0.38111925f,0.19354389f,0.89186842f)),
            new Pose(17, new Quaternion(-0.16321454f,0.95694935f,0.18953783f,-0.14725610f), new Quaternion(0.19432446f,0.11250763f,-0.05475759f,0.97292427f), new Quaternion(-0.14665190f,0.37183464f,0.19415467f,0.89584384f)),
            new Pose(18, new Quaternion(-0.19328324f,0.95294861f,0.15860228f,-0.17139385f), new Quaternion(0.17589679f,0.09761105f,-0.05255344f,0.97814648f), new Quaternion(-0.13480425f,0.37010334f,0.20209107f,0.89666634f)),
            new Pose(19, new Quaternion(-0.19881359f,0.94370228f,0.22762929f,-0.13447701f), new Quaternion(0.31458369f,0.12312938f,-0.08341641f,0.93750625f), new Quaternion(-0.13580836f,0.40992184f,0.20108759f,0.87925193f)),
            new Pose(20, new Quaternion(-0.23121347f,0.92954377f,0.27773102f,-0.07317235f), new Quaternion(0.45465360f,0.15145776f,-0.10061968f,0.87190959f), new Quaternion(-0.13418909f,0.45274225f,0.20229267f,0.85796004f)),
            new Pose(21, new Quaternion(-0.27532180f,0.89622034f,0.34709693f,-0.02259934f), new Quaternion(0.54819506f,0.17691756f,-0.09702398f,0.81164568f), new Quaternion(-0.11927351f,0.49732792f,0.18373557f,0.83945221f)),
            new Pose(22, new Quaternion(-0.32266661f,0.83602416f,0.44375677f,-0.00545810f), new Quaternion(0.59140996f,0.19446591f,-0.08623186f,0.77780546f), new Quaternion(-0.09853477f,0.53065558f,0.16822340f,0.82486147f)),
            new Pose(23, new Quaternion(-0.36659942f,0.77100117f,0.52072966f,-0.00163992f), new Quaternion(0.62243124f,0.19882644f,-0.08231055f,0.75251071f), new Quaternion(-0.08416443f,0.54615440f,0.16527951f,0.81689314f)),
            new Pose(24, new Quaternion(-0.41754285f,0.73542575f,0.53367276f,-0.00055942f), new Quaternion(0.60953014f,0.19381773f,-0.08669681f,0.76380060f), new Quaternion(-0.08509919f,0.54725270f,0.15662976f,0.81776508f)),
            new Pose(25, new Quaternion(-0.45914438f,0.72045755f,0.51969188f,-0.00690778f), new Quaternion(0.57848886f,0.18265453f,-0.09348000f,0.78946149f), new Quaternion(-0.08580934f,0.53865877f,0.15059686f,0.82450232f)),
            new Pose(26, new Quaternion(-0.48932628f,0.71640496f,0.49689135f,-0.02056019f), new Quaternion(0.53620944f,0.16876244f,-0.10020239f,0.82094955f), new Quaternion(-0.08714887f,0.52542688f,0.14039507f,0.83463818f)),
            new Pose(27, new Quaternion(-0.50241801f,0.72837422f,0.46444672f,-0.03655653f), new Quaternion(0.48622789f,0.15173301f,-0.10565214f,0.85404751f), new Quaternion(-0.08694748f,0.50624158f,0.11945062f,0.84964177f)),
            new Pose(28, new Quaternion(-0.53112979f,0.72373855f,0.43823331f,-0.04533448f), new Quaternion(0.44544905f,0.14891719f,-0.10000795f,0.87715291f), new Quaternion(-0.09832296f,0.49621591f,0.10621782f,0.85604915f)),
            new Pose(29, new Quaternion(-0.55303464f,0.72190571f,0.41269423f,-0.05184890f), new Quaternion(0.41207865f,0.14904176f,-0.09378244f,0.89397013f), new Quaternion(-0.11137615f,0.48418162f,0.09303559f,0.86284871f)),
            new Pose(30, new Quaternion(-0.55785992f,0.73270302f,0.38465748f,-0.06306521f), new Quaternion(0.38798533f,0.14529422f,-0.09113176f,0.90556721f), new Quaternion(-0.11961666f,0.46472649f,0.07707977f,0.87394500f)),
            new Pose(31, new Quaternion(-0.55975640f,0.74407874f,0.35694703f,-0.07488939f), new Quaternion(0.36534305f,0.14316186f,-0.08686477f,0.91568753f), new Quaternion(-0.12905204f,0.44229890f,0.06418407f,0.88521052f)),
            new Pose(32, new Quaternion(-0.55889778f,0.75768544f,0.32623862f,-0.08434701f), new Quaternion(0.33736356f,0.14042959f,-0.08188720f,0.92723236f), new Quaternion(-0.13744109f,0.41727383f,0.05032030f,0.89691715f)),
            new Pose(33, new Quaternion(-0.55587617f,0.76924190f,0.30067250f,-0.09415220f), new Quaternion(0.31405063f,0.13689501f,-0.07838491f,0.93620925f), new Quaternion(-0.14451405f,0.39273439f,0.03892839f,0.90739185f)),
            new Pose(34, new Quaternion(-0.55290803f,0.77635343f,0.28466167f,-0.10264402f), new Quaternion(0.29821764f,0.13306110f,-0.07591760f,0.94212393f), new Quaternion(-0.15256860f,0.37160651f,0.03298712f,0.91517390f)),
            new Pose(35, new Quaternion(-0.54911187f,0.78205583f,0.27473086f,-0.10671357f), new Quaternion(0.28172498f,0.12943627f,-0.07309658f,0.94791043f), new Quaternion(-0.16240591f,0.35429700f,0.02910214f,0.92046239f)),
            new Pose(36, new Quaternion(-0.54297936f,0.78811380f,0.27005045f,-0.10546473f), new Quaternion(0.26293651f,0.12644180f,-0.06938830f,0.95397176f), new Quaternion(-0.17396248f,0.34208371f,0.02659203f,0.92304315f)),
            new Pose(37, new Quaternion(-0.53357153f,0.79476020f,0.27190719f,-0.09861101f), new Quaternion(0.24366357f,0.12426729f,-0.06512197f,0.95965871f), new Quaternion(-0.18695801f,0.33646398f,0.02669659f,0.92256489f)),
            new Pose(38, new Quaternion(-0.52063520f,0.80209634f,0.27920173f,-0.08733182f), new Quaternion(0.22393336f,0.12352336f,-0.06019965f,0.96486882f), new Quaternion(-0.20114614f,0.33590888f,0.02801814f,0.91973933f)),
            new Pose(39, new Quaternion(-0.50549612f,0.80902264f,0.29138414f,-0.07107263f), new Quaternion(0.20666417f,0.12599338f,-0.05507746f,0.96870123f), new Quaternion(-0.21636629f,0.34021234f,0.03350703f,0.91450450f)),
            new Pose(40, new Quaternion(-0.48640327f,0.81616151f,0.30799327f,-0.04931931f), new Quaternion(0.19331913f,0.13298961f,-0.05009155f,0.97078953f), new Quaternion(-0.22873127f,0.35060745f,0.04523011f,0.90703399f)),
            new Pose(41, new Quaternion(-0.46027918f,0.82462921f,0.32792820f,-0.02434820f), new Quaternion(0.18390075f,0.14543775f,-0.04520032f,0.97107430f), new Quaternion(-0.23335360f,0.36647044f,0.06050510f,0.89865714f)),
            new Pose(42, new Quaternion(-0.42743153f,0.83392514f,0.34909968f,0.00075065f), new Quaternion(0.17945161f,0.16168178f,-0.04098611f,0.96952373f), new Quaternion(-0.22976860f,0.38732521f,0.07702878f,0.88952355f)),
            new Pose(43, new Quaternion(-0.39216685f,0.84336412f,0.36678237f,0.02031801f), new Quaternion(0.18020990f,0.17552280f,-0.03841905f,0.96707813f), new Quaternion(-0.22299739f,0.41148070f,0.09069037f,0.87905122f)),
            new Pose(44, new Quaternion(-0.35981422f,0.85158329f,0.38013135f,0.02897909f), new Quaternion(0.18601832f,0.18302610f,-0.03811157f,0.96459636f), new Quaternion(-0.21505467f,0.43572323f,0.10126630f,0.86812550f)),
            new Pose(45, new Quaternion(-0.33066355f,0.85612452f,0.39643997f,0.02340445f), new Quaternion(0.20943678f,0.18435449f,-0.04244260f,0.95934784f), new Quaternion(-0.20794427f,0.45832440f,0.11099837f,0.85695816f)),
            new Pose(46, new Quaternion(-0.30059186f,0.85816154f,0.41610369f,0.00781198f), new Quaternion(0.24502060f,0.18161030f,-0.04998263f,0.95104382f), new Quaternion(-0.19604551f,0.47866427f,0.11811425f,0.84764126f)),
            new Pose(47, new Quaternion(-0.26873788f,0.85837178f,0.43694705f,-0.00742401f), new Quaternion(0.27914345f,0.17878266f,-0.05725086f,0.94172078f), new Quaternion(-0.17561642f,0.49704511f,0.12242239f,0.84090296f)),
            new Pose(48, new Quaternion(-0.24028224f,0.85901467f,0.45185357f,-0.01366006f), new Quaternion(0.29871053f,0.17999667f,-0.06044590f,0.93526441f), new Quaternion(-0.15353371f,0.51159938f,0.12564919f,0.83600583f)),
            new Pose(49, new Quaternion(-0.22444805f,0.86239219f,0.45373810f,-0.00495100f), new Quaternion(0.29165925f,0.19060582f,-0.05583221f,0.93567466f), new Quaternion(-0.14296137f,0.51986192f,0.13107546f,0.83194042f)),
            new Pose(50, new Quaternion(-0.20607191f,0.86585264f,0.45584081f,0.00653700f), new Quaternion(0.28347945f,0.20001888f,-0.05139957f,0.93647741f), new Quaternion(-0.13701183f,0.52689511f,0.13994209f,0.82705835f)),
        };

        // Stay high for the back edge of the arc, then settle outwards.
        static readonly Pose[] up =
        {
            new Pose(0, new Quaternion(-0.11796754f,0.90357141f,0.38208262f,-0.15380262f), new Quaternion(0.34880079f,0.15623008f,-0.07862609f,0.92073238f), new Quaternion(-0.13271598f,0.43364518f,0.16851626f,0.87518032f)),
            new Pose(1, new Quaternion(-0.05161977f,0.92056166f,0.35176933f,-0.16174044f), new Quaternion(0.42260865f,0.17553173f,-0.08305088f,0.88526442f), new Quaternion(-0.15569311f,0.46104878f,0.18374706f,0.85406715f)),
            new Pose(2, new Quaternion(0.01586416f,0.92039032f,0.35319836f,-0.16697574f), new Quaternion(0.51422415f,0.19298262f,-0.08389442f,0.83144029f), new Quaternion(-0.14557797f,0.49262041f,0.20079682f,0.83415396f)),
            new Pose(3, new Quaternion(0.06634725f,0.90882430f,0.36946009f,-0.18203207f), new Quaternion(0.56553522f,0.20509072f,-0.07814829f,0.79498462f), new Quaternion(-0.12958337f,0.52300157f,0.20947261f,0.81596491f)),
            new Pose(4, new Quaternion(0.07997785f,0.91100255f,0.34612385f,-0.20946640f), new Quaternion(0.56092847f,0.21625208f,-0.06835238f,0.79619234f), new Quaternion(-0.14280069f,0.55243678f,0.20150845f,0.79612556f)),
            new Pose(5, new Quaternion(0.08906776f,0.91130195f,0.31625680f,-0.24814779f), new Quaternion(0.57030183f,0.22009678f,-0.06550028f,0.78868431f), new Quaternion(-0.15339924f,0.57409644f,0.19780459f,0.77958662f)),
            new Pose(6, new Quaternion(0.09057724f,0.91072197f,0.27237643f,-0.29697194f), new Quaternion(0.58282905f,0.22130521f,-0.06615412f,0.77907505f), new Quaternion(-0.15954487f,0.58026172f,0.19688628f,0.77400101f)),
            new Pose(7, new Quaternion(0.07415791f,0.91255452f,0.21406591f,-0.34047121f), new Quaternion(0.58745994f,0.22078047f,-0.06637556f,0.77571972f), new Quaternion(-0.16087785f,0.58088151f,0.19535531f,0.77364804f)),
            new Pose(8, new Quaternion(0.04132744f,0.91744459f,0.14031929f,-0.36999725f), new Quaternion(0.57590467f,0.21950209f,-0.06768775f,0.78458334f), new Quaternion(-0.16157599f,0.57620481f,0.19327104f,0.77751368f)),
            new Pose(9, new Quaternion(0.01093086f,0.92032240f,0.05606701f,-0.38696730f), new Quaternion(0.53865325f,0.21570704f,-0.07039634f,0.81139849f), new Quaternion(-0.16260041f,0.55305604f,0.19279017f,0.79405420f)),
            new Pose(10, new Quaternion(-0.00626031f,0.92028127f,-0.02209056f,-0.39058315f), new Quaternion(0.47867770f,0.20141082f,-0.07594510f,0.85119544f), new Quaternion(-0.16072143f,0.51570312f,0.19427474f,0.81882613f)),
            new Pose(11, new Quaternion(-0.00915103f,0.92215838f,-0.07798432f,-0.37875932f), new Quaternion(0.41457706f,0.17673686f,-0.08125554f,0.88898115f), new Quaternion(-0.15299207f,0.47311949f,0.19692393f,0.84496884f)),
            new Pose(12, new Quaternion(-0.00602778f,0.92932990f,-0.09822996f,-0.35589393f), new Quaternion(0.36107357f,0.14732955f,-0.08472353f,0.91691974f), new Quaternion(-0.14720121f,0.43383323f,0.19926842f,0.86626360f)),
            new Pose(13, new Quaternion(-0.00533558f,0.94169456f,-0.08952339f,-0.32429684f), new Quaternion(0.32484959f,0.11993097f,-0.08714634f,0.93407431f), new Quaternion(-0.15001035f,0.40329178f,0.19776353f,0.88076229f)),
            new Pose(14, new Quaternion(-0.0096f,0.956264f,-0.064314f,-0.285184f), new Quaternion(0.304057f,0.10349f,-0.08759f,0.942957f), new Quaternion(-0.160614f,0.385586f,0.192813f,0.88789f)),
            new Pose(15, new Quaternion(-0.006106f,0.965023f,-0.038368f,-0.259272f), new Quaternion(0.290613f,0.097958f,-0.085717f,0.947946f), new Quaternion(-0.173538f,0.374607f,0.187063f,0.891382f)),
            new Pose(16, new Quaternion(0.003255f,0.968478f,-0.014998f,-0.248625f), new Quaternion(0.293718f,0.096669f,-0.08703f,0.947001f), new Quaternion(-0.175878f,0.375355f,0.180401f,0.891982f)),
            new Pose(17, new Quaternion(-0.043661f,0.977054f,-0.012704f,-0.20808f), new Quaternion(0.247534f,0.110252f,-0.069962f,0.96004f), new Quaternion(-0.178446f,0.388185f,0.182098f,0.885613f)),
            new Pose(18, new Quaternion(-0.108996f,0.978144f,-0.01318f,-0.17658f), new Quaternion(0.213915f,0.129577f,-0.056112f,0.966593f), new Quaternion(-0.165285f,0.405501f,0.18688f,0.87939f)),
            new Pose(19, new Quaternion(-0.168732f,0.974666f,0.101668f,-0.10592f), new Quaternion(0.352645f,0.15196f,-0.081103f,0.919767f), new Quaternion(-0.15746f,0.433533f,0.195973f,0.865362f)),
            new Pose(20, new Quaternion(-0.221879f,0.950242f,0.214957f,-0.040045f), new Quaternion(0.49111f,0.165979f,-0.097938f,0.849511f), new Quaternion(-0.144255f,0.460975f,0.201708f,0.85206f)),
            new Pose(21, new Quaternion(-0.270456f,0.909471f,0.314945f,0.022933f), new Quaternion(0.593463f,0.171643f,-0.103734f,0.779474f), new Quaternion(-0.116591f,0.485845f,0.197717f,0.843367f)),
            new Pose(22, new Quaternion(-0.32898377f,0.82352888f,0.46213615f,0.00020680f), new Quaternion(0.59482532f,0.19056259f,-0.08924552f,0.77582471f), new Quaternion(-0.10594336f,0.52800292f,0.16311435f,0.82666960f)),
            new Pose(23, new Quaternion(-0.37308357f,0.75778911f,0.53531403f,0.00179044f), new Quaternion(0.61855529f,0.19868090f,-0.08256970f,0.75570993f), new Quaternion(-0.09327752f,0.54917914f,0.15674941f,0.81555576f)),
            new Pose(24, new Quaternion(-0.42136692f,0.72815934f,0.54056634f,0.00468162f), new Quaternion(0.60447837f,0.19517812f,-0.08567441f,0.76757495f), new Quaternion(-0.09224336f,0.55099879f,0.14948243f,0.81581033f)),
            new Pose(25, new Quaternion(-0.46027161f,0.71792082f,0.52224223f,-0.00167217f), new Quaternion(0.57507114f,0.18423086f,-0.09218225f,0.79174150f), new Quaternion(-0.08966728f,0.54079303f,0.14624605f,0.82347725f)),
            new Pose(26, new Quaternion(-0.48870825f,0.71649623f,0.49750985f,-0.01677309f), new Quaternion(0.53472333f,0.17060667f,-0.09883167f,0.82170349f), new Quaternion(-0.08879876f,0.52618208f,0.13912998f,0.83420025f)),
            new Pose(27, new Quaternion(-0.50200366f,0.72948863f,0.46331427f,-0.03433004f), new Quaternion(0.48609580f,0.15342496f,-0.10463599f,0.85394553f), new Quaternion(-0.08806880f,0.50642445f,0.12071266f,0.84923884f)),
            new Pose(28, new Quaternion(-0.53046828f,0.72475005f,0.43735029f,-0.04544769f), new Quaternion(0.44651897f,0.14973596f,-0.09976586f,0.87649685f), new Quaternion(-0.09829638f,0.49596161f,0.10789094f,0.85599033f)),
            new Pose(29, new Quaternion(-0.55219661f,0.72239148f,0.41283845f,-0.05285704f), new Quaternion(0.41396102f,0.14961502f,-0.09386257f,0.89299577f), new Quaternion(-0.11118850f,0.48430564f,0.09456152f,0.86263740f)),
            new Pose(30, new Quaternion(-0.55705561f,0.73293078f,0.38525689f,-0.06386425f), new Quaternion(0.38956618f,0.14542641f,-0.09139286f,0.90484070f), new Quaternion(-0.11941840f,0.46501636f,0.07807044f,0.87372996f)),
            new Pose(31, new Quaternion(-0.55943266f,0.74420175f,0.35708803f,-0.07541218f), new Quaternion(0.36582646f,0.14242862f,-0.08727499f,0.91556986f), new Quaternion(-0.12838624f,0.44234028f,0.06403792f,0.88529724f)),
            new Pose(32, new Quaternion(-0.55894154f,0.75771928f,0.32601873f,-0.08460285f), new Quaternion(0.33699905f,0.13947355f,-0.08217174f,0.92748400f), new Quaternion(-0.13701773f,0.41724642f,0.04980922f,0.89702320f)),
            new Pose(33, new Quaternion(-0.55591016f,0.76923884f,0.30061112f,-0.09417246f), new Quaternion(0.31350978f,0.13625556f,-0.07848550f,0.93647534f), new Quaternion(-0.14457520f,0.39272078f,0.03872550f,0.90739668f)),
            new Pose(34, new Quaternion(-0.55280660f,0.77642787f,0.28464831f,-0.10266430f), new Quaternion(0.29771475f,0.13293895f,-0.07583768f,0.94230664f), new Quaternion(-0.15288657f,0.37175478f,0.03295887f,0.91506163f)),
            new Pose(35, new Quaternion(-0.54902431f,0.78211753f,0.27466945f,-0.10686986f), new Quaternion(0.28148002f,0.12979115f,-0.07292416f,0.94794795f), new Quaternion(-0.16279836f,0.35461103f,0.02911596f,0.92027168f)),
            new Pose(36, new Quaternion(-0.54306455f,0.78802580f,0.27011127f,-0.10552787f), new Quaternion(0.26314506f,0.12687116f,-0.06931379f,0.95386266f), new Quaternion(-0.17425868f,0.34226236f,0.02670636f,0.92291774f)),
            new Pose(37, new Quaternion(-0.53384081f,0.79457257f,0.27200566f,-0.09839380f), new Quaternion(0.24396367f,0.12447664f,-0.06514280f,0.95955391f), new Quaternion(-0.18710682f,0.33639436f,0.02688211f,0.92255473f)),
            new Pose(38, new Quaternion(-0.52102343f,0.80195202f,0.27904024f,-0.08685667f), new Quaternion(0.22376712f,0.12353139f,-0.06015493f,0.96490914f), new Quaternion(-0.20119626f,0.33571210f,0.02818101f,0.91979524f)),
            new Pose(39, new Quaternion(-0.50593323f,0.80900367f,0.29082715f,-0.07045712f), new Quaternion(0.20579372f,0.12588544f,-0.05487580f,0.96891199f), new Quaternion(-0.21633477f,0.33995809f,0.03361851f,0.91460240f)),
            new Pose(40, new Quaternion(-0.48682753f,0.81627038f,0.30711718f,-0.04879210f), new Quaternion(0.19180180f,0.13284581f,-0.04973759f,0.97112833f), new Quaternion(-0.22860764f,0.35034380f,0.04527794f,0.90716463f)),
            new Pose(41, new Quaternion(-0.46066551f,0.82483064f,0.32689325f,-0.02413503f), new Quaternion(0.18191804f,0.14536347f,-0.04473931f,0.97148015f), new Quaternion(-0.23318299f,0.36628566f,0.06046274f,0.89877960f)),
            new Pose(42, new Quaternion(-0.42796332f,0.83415618f,0.34789388f,0.00084184f), new Quaternion(0.17690171f,0.16162956f,-0.04042905f,0.97002431f), new Quaternion(-0.22937665f,0.38721680f,0.07684299f,0.88968795f)),
            new Pose(43, new Quaternion(-0.39272876f,0.84367417f,0.36545406f,0.02052655f), new Quaternion(0.17750177f,0.17541174f,-0.03788004f,0.96762025f), new Quaternion(-0.22244433f,0.41135573f,0.09046780f,0.87927274f)),
            new Pose(44, new Quaternion(-0.36041333f,0.85192617f,0.37875201f,0.02951175f), new Quaternion(0.18311289f,0.18278834f,-0.03758362f,0.96521788f), new Quaternion(-0.21433557f,0.43549782f,0.10107841f,0.86843829f)),
            new Pose(45, new Quaternion(-0.33118465f,0.85645795f,0.39524515f,0.02403716f), new Quaternion(0.20683530f,0.18413102f,-0.04198983f,0.95997489f), new Quaternion(-0.20731175f,0.45810246f,0.11089217f,0.85724378f)),
            new Pose(46, new Quaternion(-0.30099946f,0.85841844f,0.41526880f,0.00830277f), new Quaternion(0.24314032f,0.18149860f,-0.04965312f,0.95156482f), new Quaternion(-0.19559956f,0.47854572f,0.11804645f,0.84782064f)),
            new Pose(47, new Quaternion(-0.26900897f,0.85850715f,0.43651800f,-0.00718918f), new Quaternion(0.27811271f,0.17878458f,-0.05705684f,0.94203711f), new Quaternion(-0.17538977f,0.49704076f,0.12236928f,0.84096057f)),
            new Pose(48, new Quaternion(-0.24039877f,0.85905398f,0.45171788f,-0.01362525f), new Quaternion(0.29835434f,0.18004583f,-0.06036522f,0.93537384f), new Quaternion(-0.15346814f,0.51164545f,0.12561763f,0.83599442f)),
            new Pose(49, new Quaternion(-0.22444805f,0.86239219f,0.45373810f,-0.00495100f), new Quaternion(0.29165950f,0.19060497f,-0.05583267f,0.93567473f), new Quaternion(-0.14296161f,0.51986271f,0.13107552f,0.83193987f)),
            new Pose(50, new Quaternion(-0.20607191f,0.86585264f,0.45584081f,0.00653700f), new Quaternion(0.28347945f,0.20001888f,-0.05139957f,0.93647741f), new Quaternion(-0.13701183f,0.52689511f,0.13994209f,0.82705835f)),
        };
        // Drop diagonally, skim the floor in front, then lift the guard.
        static readonly Pose[] down =
        {
            new Pose(0, new Quaternion(-0.19973691f,0.90583861f,0.34554985f,-0.14197494f), new Quaternion(0.24472429f,0.25836484f,-0.03066605f,0.93403278f), new Quaternion(-0.14420266f,0.35779773f,0.11026796f,0.91598436f)),
            new Pose(1, new Quaternion(-0.17776207f,0.91482562f,0.32663097f,-0.15750220f), new Quaternion(0.27674441f,0.23554812f,-0.04102187f,0.93072382f), new Quaternion(-0.12148008f,0.40766916f,0.11985419f,0.89704148f)),
            new Pose(2, new Quaternion(-0.15373329f,0.92186401f,0.31082041f,-0.17298410f), new Quaternion(0.31117541f,0.20873543f,-0.05348642f,0.92560174f), new Quaternion(-0.08982182f,0.45169498f,0.12457865f,0.87885371f)),
            new Pose(3, new Quaternion(-0.14911454f,0.92105322f,0.30661256f,-0.18818756f), new Quaternion(0.33043954f,0.20030372f,-0.05860231f,0.92046396f), new Quaternion(-0.06548023f,0.47358835f,0.12205310f,0.86978702f)),
            new Pose(4, new Quaternion(-0.13952741f,0.91198944f,0.30265384f,-0.23918198f), new Quaternion(0.35544844f,0.18405600f,-0.06874168f,0.91381310f), new Quaternion(-0.04316241f,0.47157889f,0.11315197f,0.87346837f)),
            new Pose(5, new Quaternion(-0.13944900f,0.89955117f,0.29769023f,-0.28764944f), new Quaternion(0.37782266f,0.16208533f,-0.08189636f,0.90789392f), new Quaternion(-0.02843033f,0.47284791f,0.10892394f,0.87392342f)),
            new Pose(6, new Quaternion(-0.16008796f,0.89346052f,0.27587698f,-0.31621518f), new Quaternion(0.37627455f,0.14124087f,-0.09049129f,0.91119691f), new Quaternion(-0.02530584f,0.47694364f,0.10717997f,0.87200736f)),
            new Pose(7, new Quaternion(-0.18403392f,0.89469984f,0.25095619f,-0.32041333f), new Quaternion(0.36261859f,0.12165622f,-0.09575644f,0.91898761f), new Quaternion(-0.02517310f,0.48140615f,0.10788107f,0.86946886f)),
            new Pose(8, new Quaternion(-0.20129933f,0.90227708f,0.23473765f,-0.30045447f), new Quaternion(0.35042330f,0.10481178f,-0.09962993f,0.92536040f), new Quaternion(-0.02748911f,0.48606972f,0.11549060f,0.86581898f)),
            new Pose(9, new Quaternion(-0.21148936f,0.91401193f,0.22792523f,-0.26058499f), new Quaternion(0.34120284f,0.09361492f,-0.10161322f,0.92978042f), new Quaternion(-0.03326338f,0.48960545f,0.13003198f,0.86155193f)),
            new Pose(10, new Quaternion(-0.21265323f,0.92880872f,0.22650000f,-0.20196714f), new Quaternion(0.32555408f,0.09131569f,-0.09804961f,0.93598198f), new Quaternion(-0.04096109f,0.49027331f,0.14592311f,0.85828941f)),
            new Pose(11, new Quaternion(-0.19946766f,0.94270585f,0.23356566f,-0.13025139f), new Quaternion(0.29826837f,0.09925160f,-0.08744303f,0.94527182f), new Quaternion(-0.04872273f,0.48615321f,0.15883351f,0.85793535f)),
            new Pose(12, new Quaternion(-0.17766868f,0.95002777f,0.25149887f,-0.05127762f), new Quaternion(0.26550361f,0.11714442f,-0.07280378f,0.95419318f), new Quaternion(-0.05965034f,0.47644557f,0.17273005f,0.86000336f)),
            new Pose(13, new Quaternion(-0.14869074f,0.94817577f,0.27947563f,0.02733385f), new Quaternion(0.24388819f,0.14037626f,-0.06078238f,0.95766307f), new Quaternion(-0.06990554f,0.45941347f,0.19158813f,0.86449203f)),
            new Pose(14, new Quaternion(-0.12569435f,0.92687155f,0.34095398f,0.09412995f), new Quaternion(0.22906117f,0.15930263f,-0.05246377f,0.95885411f), new Quaternion(-0.08725660f,0.43812054f,0.21044557f,0.86956848f)),
            new Pose(15, new Quaternion(-0.11677593f,0.87771450f,0.44111675f,0.14627592f), new Quaternion(0.22746599f,0.15776436f,-0.05249807f,0.95948610f), new Quaternion(-0.10625215f,0.41072266f,0.22134024f,0.87808079f)),
            new Pose(16, new Quaternion(-0.10955401f,0.81111204f,0.54658503f,0.17703101f), new Quaternion(0.22643793f,0.13968587f,-0.05676791f,0.96228433f), new Quaternion(-0.11297354f,0.38366619f,0.21798561f,0.89023564f)),
            new Pose(17, new Quaternion(-0.10534900f,0.77390299f,0.59621499f,0.18575100f), new Quaternion(0.23838674f,0.13188594f,-0.06170652f,0.96019277f), new Quaternion(-0.11601368f,0.37116634f,0.21638264f,0.89551936f)),
            new Pose(18, new Quaternion(-0.10902423f,0.76041324f,0.61175821f,0.18877846f), new Quaternion(0.23628640f,0.12817965f,-0.06215393f,0.96118448f), new Quaternion(-0.11628376f,0.36742110f,0.21585475f,0.89715469f)),
            new Pose(19, new Quaternion(-0.12217241f,0.76889371f,0.60263092f,0.17524937f), new Quaternion(0.22971330f,0.12368726f,-0.06162611f,0.96339788f), new Quaternion(-0.11012914f,0.36598330f,0.21175635f,0.89949266f)),
            new Pose(20, new Quaternion(-0.14936582f,0.78283936f,0.57269946f,0.19200967f), new Quaternion(0.25441009f,0.14179778f,-0.06288612f,0.95457542f), new Quaternion(-0.10251022f,0.39543607f,0.21789161f,0.88636630f)),
            new Pose(21, new Quaternion(-0.17511854f,0.78166062f,0.55363973f,0.22764715f), new Quaternion(0.35171822f,0.17027828f,-0.07014431f,0.91781228f), new Quaternion(-0.10008728f,0.44823976f,0.22913406f,0.85823146f)),
            new Pose(22, new Quaternion(-0.20046946f,0.76562998f,0.54611948f,0.27454735f), new Quaternion(0.45074562f,0.19777069f,-0.07169125f,0.86751110f), new Quaternion(-0.10406623f,0.50071819f,0.23243877f,0.82729906f)),
            new Pose(23, new Quaternion(-0.21785413f,0.75299300f,0.54519419f,0.29716060f), new Quaternion(0.48560255f,0.21180641f,-0.06907529f,0.84531462f), new Quaternion(-0.10898541f,0.52376781f,0.22094079f,0.81545976f)),
            new Pose(24, new Quaternion(-0.21887199f,0.76225047f,0.53824297f,0.28524337f), new Quaternion(0.46344635f,0.20883820f,-0.07039743f,0.85828217f), new Quaternion(-0.11306009f,0.51394194f,0.21195839f,0.82350151f)),
            new Pose(25, new Quaternion(-0.22090105f,0.79220870f,0.51497588f,0.24167736f), new Quaternion(0.39563832f,0.19274388f,-0.07105724f,0.89513741f), new Quaternion(-0.11661383f,0.47903933f,0.20511113f,0.84548918f)),
            new Pose(26, new Quaternion(-0.23269715f,0.82636801f,0.47241344f,0.19948305f), new Quaternion(0.32217083f,0.17381145f,-0.06687722f,0.92818262f), new Quaternion(-0.13210569f,0.44211916f,0.19049539f,0.86648153f)),
            new Pose(27, new Quaternion(-0.24807254f,0.85728401f,0.42133959f,0.16123612f), new Quaternion(0.25655179f,0.14954235f,-0.06118921f,0.95292924f), new Quaternion(-0.15196874f,0.40736083f,0.17229499f,0.88389880f)),
            new Pose(28, new Quaternion(-0.26100745f,0.88046157f,0.37479631f,0.12724095f), new Quaternion(0.20857824f,0.12031974f,-0.05662013f,0.96892334f), new Quaternion(-0.17220315f,0.37914085f,0.15334014f,0.89615015f)),
            new Pose(29, new Quaternion(-0.26930634f,0.89522777f,0.34164241f,0.09654945f), new Quaternion(0.18152740f,0.08922963f,-0.05564679f,0.97774706f), new Quaternion(-0.19261837f,0.35804536f,0.13378725f,0.90377135f)),
            new Pose(30, new Quaternion(-0.27357780f,0.90169830f,0.32666378f,0.07339028f), new Quaternion(0.17178996f,0.06039510f,-0.05852217f,0.98153747f), new Quaternion(-0.21133872f,0.34640200f,0.11402068f,0.90683013f)),
            new Pose(31, new Quaternion(-0.27482833f,0.90143738f,0.32821668f,0.06445042f), new Quaternion(0.17053129f,0.03784610f,-0.06247922f,0.98264088f), new Quaternion(-0.22397295f,0.34735319f,0.09637254f,0.90548010f)),
            new Pose(32, new Quaternion(-0.27585409f,0.89614432f,0.34044519f,0.07019225f), new Quaternion(0.16964917f,0.02623608f,-0.06443980f,0.98304544f), new Quaternion(-0.23054738f,0.35738803f,0.08317307f,0.90122358f)),
            new Pose(33, new Quaternion(-0.27626197f,0.88645766f,0.36027998f,0.08983581f), new Quaternion(0.16979297f,0.02838691f,-0.06408868f,0.98298381f), new Quaternion(-0.23347624f,0.37394685f,0.07614807f,0.89434561f)),
            new Pose(34, new Quaternion(-0.27501478f,0.87107430f,0.38775845f,0.12344964f), new Quaternion(0.17093659f,0.04436576f,-0.06095413f,0.98239348f), new Quaternion(-0.23448267f,0.39756878f,0.07299942f,0.88409730f)),
            new Pose(35, new Quaternion(-0.27006552f,0.85030683f,0.41975593f,0.16687678f), new Quaternion(0.17270145f,0.07237670f,-0.05608365f,0.98070916f), new Quaternion(-0.23489810f,0.42540227f,0.07239942f,0.87098456f)),
            new Pose(36, new Quaternion(-0.26111995f,0.82464820f,0.45369275f,0.21432362f), new Quaternion(0.17444973f,0.10850666f,-0.05001792f,0.97739030f), new Quaternion(-0.23546350f,0.45445905f,0.07425211f,0.85586830f)),
            new Pose(37, new Quaternion(-0.25115788f,0.79877670f,0.48540576f,0.25150896f), new Quaternion(0.17612642f,0.14255097f,-0.04384946f,0.97300356f), new Quaternion(-0.23539176f,0.47805233f,0.08085578f,0.84232953f)),
            new Pose(38, new Quaternion(-0.24080050f,0.77776120f,0.51239830f,0.27303957f), new Quaternion(0.17724955f,0.16978149f,-0.03888550f,0.96863035f), new Quaternion(-0.23376707f,0.49511487f,0.09360347f,0.83153630f)),
            new Pose(39, new Quaternion(-0.22895418f,0.76696390f,0.53147066f,0.27728197f), new Quaternion(0.17800270f,0.18939414f,-0.03533996f,0.96498497f), new Quaternion(-0.23028571f,0.50747146f,0.10755341f,0.82333072f)),
            new Pose(40, new Quaternion(-0.22008158f,0.76533452f,0.54453038f,0.26327522f), new Quaternion(0.17828774f,0.20225491f,-0.03293751f,0.96240405f), new Quaternion(-0.22697312f,0.51767128f,0.11587487f,0.81674517f)),
            new Pose(41, new Quaternion(-0.22988479f,0.75792687f,0.56561570f,0.22973621f), new Quaternion(0.17911618f,0.20668174f,-0.03223364f,0.96133295f), new Quaternion(-0.22970378f,0.52906248f,0.11084273f,0.80934724f)),
            new Pose(42, new Quaternion(-0.27497164f,0.71407832f,0.61876437f,0.17780159f), new Quaternion(0.17813353f,0.20476139f,-0.03242443f,0.96191989f), new Quaternion(-0.23349663f,0.54457905f,0.09011280f,0.80049526f)),
            new Pose(43, new Quaternion(-0.30944982f,0.70976604f,0.61652949f,0.14270374f), new Quaternion(0.20635925f,0.21419997f,-0.03505293f,0.95409933f), new Quaternion(-0.22185492f,0.55067028f,0.09658968f,0.79888239f)),
            new Pose(44, new Quaternion(-0.32728904f,0.71654496f,0.60487859f,0.11647788f), new Quaternion(0.24217717f,0.22333249f,-0.03827470f,0.94340228f), new Quaternion(-0.19612451f,0.54930134f,0.11117026f,0.80463929f)),
            new Pose(45, new Quaternion(-0.33079791f,0.72081035f,0.60143630f,0.09633048f), new Quaternion(0.27376495f,0.22969529f,-0.04093320f,0.93306875f), new Quaternion(-0.16786743f,0.54378642f,0.12598410f,0.81255453f)),
            new Pose(46, new Quaternion(-0.32488913f,0.72078728f,0.60691284f,0.08105280f), new Quaternion(0.30239254f,0.23405246f,-0.04265312f,0.92301620f), new Quaternion(-0.14278300f,0.53743688f,0.13978452f,0.81928927f)),
            new Pose(47, new Quaternion(-0.31456662f,0.72015720f,0.61432223f,0.07091996f), new Quaternion(0.32997830f,0.23736988f,-0.04451492f,0.91257235f), new Quaternion(-0.12458016f,0.53230722f,0.15368486f,0.82310982f)),
            new Pose(48, new Quaternion(-0.30097754f,0.72142498f,0.62059019f,0.06185736f), new Quaternion(0.35675412f,0.23862947f,-0.04706024f,0.90197994f), new Quaternion(-0.11244482f,0.52845324f,0.16695631f,0.82475386f)),
            new Pose(49, new Quaternion(-0.28734696f,0.72579024f,0.62286181f,0.05199439f), new Quaternion(0.38064348f,0.23814416f,-0.04934821f,0.89216739f), new Quaternion(-0.10612150f,0.52588439f,0.17927000f,0.82464908f)),
            new Pose(50, new Quaternion(-0.27391229f,0.73388634f,0.62034415f,0.03944662f), new Quaternion(0.39895019f,0.23689661f,-0.05136170f,0.88435327f), new Quaternion(-0.10290008f,0.52430821f,0.19000195f,0.82365753f)),
            new Pose(51, new Quaternion(-0.26115504f,0.74679713f,0.61115210f,0.02419100f), new Quaternion(0.40644829f,0.23608791f,-0.05230811f,0.88109372f), new Quaternion(-0.10043117f,0.52402936f,0.19672504f,0.82256068f)),
            new Pose(52, new Quaternion(-0.24667911f,0.76583033f,0.59384126f,0.00242500f), new Quaternion(0.41046084f,0.23561568f,-0.05282414f,0.87932745f), new Quaternion(-0.10006727f,0.52398724f,0.19728759f,0.82249713f)),
        };
        // Draw the hilt back before the long step and let the point lead the recovery.
        static readonly Pose[] forward =
        {
            new Pose(0, new Quaternion(-0.19247896f,0.90226880f,0.34622292f,-0.17027196f), new Quaternion(0.31729227f,0.25568874f,-0.03817704f,0.91240967f), new Quaternion(-0.16845595f,0.30284060f,0.11823272f,0.93055424f)),
            new Pose(1, new Quaternion(-0.15049031f,0.89255996f,0.34543591f,-0.24771640f), new Quaternion(0.43148907f,0.24200847f,-0.05174886f,0.86750858f), new Quaternion(-0.19412425f,0.24663846f,0.14236987f,0.93873109f)),
            new Pose(2, new Quaternion(-0.11200590f,0.88344101f,0.35089200f,-0.28958843f), new Quaternion(0.49811563f,0.23053230f,-0.06007713f,0.83374242f), new Quaternion(-0.18840635f,0.20426564f,0.16202112f,0.94685149f)),
            new Pose(3, new Quaternion(-0.04772253f,0.86194496f,0.34005719f,-0.37300744f), new Quaternion(0.56883357f,0.22709180f,-0.06237058f,0.78801497f), new Quaternion(-0.19669700f,0.09739312f,0.11491523f,0.96882370f)),
            new Pose(4, new Quaternion(0.02391965f,0.83282189f,0.32442533f,-0.44786577f), new Quaternion(0.63466857f,0.21764044f,-0.06575025f,0.73858334f), new Quaternion(-0.18678175f,-0.00525794f,0.08036111f,0.97909500f)),
            new Pose(5, new Quaternion(0.05410375f,0.79014063f,0.29778375f,-0.53298725f), new Quaternion(0.67408845f,0.20774896f,-0.06992768f,0.70537596f), new Quaternion(-0.16816701f,-0.08981888f,0.06776129f,0.97931651f)),
            new Pose(6, new Quaternion(0.04387897f,0.75368138f,0.24194134f,-0.60951078f), new Quaternion(0.68428731f,0.20036669f,-0.07550244f,0.69706775f), new Quaternion(-0.14512633f,-0.15816070f,0.08373377f,0.97309414f)),
            new Pose(7, new Quaternion(0.02488151f,0.71939272f,0.18722666f,-0.66843189f), new Quaternion(0.68543319f,0.18963976f,-0.08572159f,0.69776064f), new Quaternion(-0.12305253f,-0.21357459f,0.11686805f,0.96207371f)),
            new Pose(8, new Quaternion(-0.02426238f,-0.67527677f,-0.16252591f,0.71902569f), new Quaternion(0.70775473f,0.16203563f,-0.11096859f,0.67861157f), new Quaternion(-0.11554322f,-0.24789351f,0.14466691f,0.95093115f)),
            new Pose(9, new Quaternion(-0.02769295f,-0.64109270f,-0.14825725f,0.75249786f), new Quaternion(0.72392821f,0.12752741f,-0.14635786f,0.66200006f), new Quaternion(-0.11094803f,-0.27119174f,0.15030235f,0.94422178f)),
            new Pose(10, new Quaternion(-0.02693718f,-0.64293222f,-0.11483112f,0.75678686f), new Quaternion(0.69835861f,0.09210097f,-0.18314235f,0.68576347f), new Quaternion(-0.11346350f,-0.30665864f,0.13293543f,0.93563598f)),
            new Pose(11, new Quaternion(-0.10931195f,-0.68481131f,-0.04754549f,0.71890458f), new Quaternion(0.61802215f,0.06075452f,-0.19787170f,0.75842225f), new Quaternion(-0.19285958f,-0.39304148f,0.11960980f,0.89107636f)),
            new Pose(12, new Quaternion(-0.01768948f,-0.69146253f,0.00201297f,0.72219291f), new Quaternion(0.55467549f,0.02090192f,-0.21120255f,0.80454440f), new Quaternion(-0.20031067f,-0.38143393f,0.10791130f,0.89595700f)),
            new Pose(13, new Quaternion(-0.02334726f,-0.65662570f,0.01384421f,0.75372803f), new Quaternion(0.58151553f,-0.02772961f,-0.26376601f,0.76908923f), new Quaternion(-0.21159466f,-0.39896910f,0.07374804f,0.88916398f)),
            new Pose(14, new Quaternion(-0.04075666f,-0.63269357f,0.05572840f,0.77131841f), new Quaternion(0.57210121f,-0.07183873f,-0.30081524f,0.75963780f), new Quaternion(-0.22635482f,-0.40797369f,0.03475602f,0.88380596f)),
            new Pose(15, new Quaternion(-0.04470914f,-0.60438850f,0.08847550f,0.79049840f), new Quaternion(0.56322942f,-0.11757196f,-0.34286112f,0.74256024f), new Quaternion(-0.22940674f,-0.41387942f,-0.01184081f,0.88087239f)),
            new Pose(16, new Quaternion(-0.03840106f,-0.57264314f,0.11675888f,0.81053844f), new Quaternion(0.53538184f,-0.15521429f,-0.36206861f,0.74711520f), new Quaternion(-0.22002943f,-0.40938330f,-0.05065670f,0.88398318f)),
            new Pose(17, new Quaternion(-0.00997694f,-0.55055985f,0.12445645f,0.82540590f), new Quaternion(0.49129206f,-0.17256504f,-0.34104365f,0.78265104f), new Quaternion(-0.21111385f,-0.37101307f,-0.07397812f,0.90128102f)),
            new Pose(18, new Quaternion(0.04251212f,-0.57194750f,0.09853466f,0.81324025f), new Quaternion(0.43756156f,-0.15017646f,-0.27820819f,0.84177616f), new Quaternion(-0.21993575f,-0.27553188f,-0.07705973f,0.93261581f)),
            new Pose(19, new Quaternion(0.08769072f,-0.61886063f,0.05937621f,0.77832919f), new Quaternion(0.37246960f,-0.10626303f,-0.20713611f,0.89837030f), new Quaternion(-0.23186815f,-0.15095886f,-0.07138932f,0.95830692f)),
            new Pose(20, new Quaternion(0.10508265f,-0.68869883f,0.00807435f,0.71734675f), new Quaternion(0.31182504f,-0.05156539f,-0.14862152f,0.93702604f), new Quaternion(-0.23904719f,-0.01494901f,-0.04611767f,0.96979695f)),
            new Pose(21, new Quaternion(-0.12564694f,0.76496421f,0.06173866f,-0.62867395f), new Quaternion(0.27133416f,0.01251517f,-0.10733996f,0.95639912f), new Quaternion(-0.23407375f,0.12848326f,-0.01007107f,0.96363899f)),
            new Pose(22, new Quaternion(-0.14645567f,0.83704493f,0.14525304f,-0.50676235f), new Quaternion(0.23772285f,0.08239498f,-0.07473773f,0.96494206f), new Quaternion(-0.22475073f,0.26632908f,0.03492060f,0.93666241f)),
            new Pose(23, new Quaternion(-0.15669047f,0.88819922f,0.22581884f,-0.36817942f), new Quaternion(0.20077719f,0.14784783f,-0.04873076f,0.96718915f), new Quaternion(-0.20907571f,0.38272801f,0.09121199f,0.89525806f)),
            new Pose(24, new Quaternion(-0.13505559f,0.90721318f,0.26619037f,-0.29642355f), new Quaternion(0.20569940f,0.17537080f,-0.04372174f,0.96178025f), new Quaternion(-0.19487373f,0.44171842f,0.14137987f,0.86424580f)),
            new Pose(25, new Quaternion(-0.10448607f,0.91865316f,0.29242513f,-0.24422649f), new Quaternion(0.21367127f,0.20499190f,-0.03848986f,0.95438013f), new Quaternion(-0.15892934f,0.47606544f,0.19717638f,0.84215476f)),
            new Pose(26, new Quaternion(-0.08235559f,0.92908543f,0.30302462f,-0.19543261f), new Quaternion(0.21751972f,0.22656999f,-0.03407515f,0.94878348f), new Quaternion(-0.14239126f,0.50799819f,0.21138908f,0.82278626f)),
            new Pose(27, new Quaternion(-0.07153489f,0.93618626f,0.30608997f,-0.15731171f), new Quaternion(0.21832727f,0.23666335f,-0.03181524f,0.94620899f), new Quaternion(-0.14653024f,0.53437289f,0.20616239f,0.80651818f)),
            new Pose(28, new Quaternion(-0.06685515f,0.93948482f,0.30524077f,-0.14045190f), new Quaternion(0.21875639f,0.24087478f,-0.03088124f,0.94507742f), new Quaternion(-0.15496585f,0.54431507f,0.20175131f,0.79937669f)),
            new Pose(29, new Quaternion(-0.06176137f,0.93973836f,0.31018512f,-0.12985581f), new Quaternion(0.21993792f,0.24032758f,-0.03116183f,0.94493328f), new Quaternion(-0.15752362f,0.54968234f,0.20026371f,0.79556903f)),
            new Pose(30, new Quaternion(-0.05657513f,0.93878653f,0.31579436f,-0.12551103f), new Quaternion(0.22746478f,0.23723474f,-0.03287993f,0.94387413f), new Quaternion(-0.15615541f,0.55329815f,0.20116253f,0.79310169f)),
            new Pose(31, new Quaternion(-0.05453364f,0.93690289f,0.32112557f,-0.12695440f), new Quaternion(0.23713462f,0.23312732f,-0.03518320f,0.94243353f), new Quaternion(-0.15624628f,0.55436626f,0.20115034f,0.79234064f)),
            new Pose(32, new Quaternion(-0.05547829f,0.93472261f,0.32654352f,-0.12878327f), new Quaternion(0.24481985f,0.22936788f,-0.03719679f,0.94131292f), new Quaternion(-0.15664004f,0.55570663f,0.20094580f,0.79137528f)),
            new Pose(33, new Quaternion(-0.06094556f,0.93251069f,0.33154867f,-0.12955663f), new Quaternion(0.24602466f,0.22724024f,-0.03792851f,0.94148562f), new Quaternion(-0.15695923f,0.55635855f,0.20072047f,0.79091103f)),
            new Pose(34, new Quaternion(-0.07405513f,0.92968864f,0.33487667f,-0.13435957f), new Quaternion(0.23786140f,0.22854411f,-0.03271233f,0.94346142f), new Quaternion(-0.15940103f,0.54993808f,0.19867475f,0.79541673f)),
            new Pose(35, new Quaternion(-0.09122576f,0.92651682f,0.33911044f,-0.13508723f), new Quaternion(0.22621822f,0.23328739f,-0.02621045f,0.94536518f), new Quaternion(-0.16362530f,0.54466594f,0.19524704f,0.79902714f)),
            new Pose(36, new Quaternion(-0.11000110f,0.92219639f,0.34723682f,-0.12992371f), new Quaternion(0.22194220f,0.24076000f,-0.02013114f,0.94465392f), new Quaternion(-0.17089124f,0.54507367f,0.18879402f,0.79877888f)),
            new Pose(37, new Quaternion(-0.11876480f,0.91832367f,0.36446736f,-0.09869199f), new Quaternion(0.22547149f,0.24872774f,-0.02791243f,0.94155085f), new Quaternion(-0.17664016f,0.56923855f,0.18156947f,0.78217534f)),
            new Pose(38, new Quaternion(-0.12810582f,0.90911537f,0.39107427f,-0.06449074f), new Quaternion(0.22720298f,0.25581586f,-0.03564378f,0.93897102f), new Quaternion(-0.17971012f,0.59172485f,0.17537617f,0.76603471f)),
            new Pose(39, new Quaternion(-0.15011159f,0.89862500f,0.40951821f,-0.04727002f), new Quaternion(0.21117832f,0.26209769f,-0.03316400f,0.94106783f), new Quaternion(-0.18453685f,0.59342774f,0.16621039f,0.76561333f)),
            new Pose(40, new Quaternion(-0.17715972f,0.89142300f,0.41574724f,-0.03367056f), new Quaternion(0.18871684f,0.26595424f,-0.03068274f,0.94483484f), new Quaternion(-0.18730772f,0.59155587f,0.15818210f,0.76808586f)),
            new Pose(41, new Quaternion(-0.20194741f,0.88661333f,0.41545576f,-0.02303372f), new Quaternion(0.17781333f,0.26651873f,-0.03623159f,0.94659255f), new Quaternion(-0.18966061f,0.59186718f,0.15287623f,0.76834299f)),
            new Pose(42, new Quaternion(-0.22736985f,0.88155115f,0.41338819f,-0.01675479f), new Quaternion(0.17659000f,0.26532368f,-0.04317501f,0.94686601f), new Quaternion(-0.19244259f,0.59081710f,0.14855411f,0.76930663f)),
            new Pose(43, new Quaternion(-0.26038113f,0.87521902f,0.40703274f,-0.02275252f), new Quaternion(0.17701713f,0.26158081f,-0.04229387f,0.94786689f), new Quaternion(-0.19652360f,0.57925500f,0.14152145f,0.77834042f)),
            new Pose(44, new Quaternion(-0.29404209f,0.86946915f,0.39418070f,-0.04673565f), new Quaternion(0.17594960f,0.24126633f,-0.04438337f,0.95334276f), new Quaternion(-0.20095041f,0.56324126f,0.13420189f,0.79016965f)),
            new Pose(45, new Quaternion(-0.32513688f,0.86217440f,0.37821628f,-0.08884679f), new Quaternion(0.18063962f,0.20291921f,-0.05082746f,0.96104614f), new Quaternion(-0.20460524f,0.54510606f,0.12825874f,0.80283608f)),
            new Pose(46, new Quaternion(-0.34639049f,0.85208212f,0.36583122f,-0.14190561f), new Quaternion(0.20220764f,0.15537978f,-0.06286652f,0.96489222f), new Quaternion(-0.20778278f,0.52640936f,0.12461627f,0.81497870f)),
            new Pose(47, new Quaternion(-0.35701821f,0.83773403f,0.36549280f,-0.19275554f), new Quaternion(0.23390861f,0.10986172f,-0.07636490f,0.96300860f), new Quaternion(-0.20673403f,0.50937815f,0.12635092f,0.82573022f)),
            new Pose(48, new Quaternion(-0.36170621f,0.82022379f,0.37935263f,-0.22911383f), new Quaternion(0.26182364f,0.07251911f,-0.08829030f,0.95832885f), new Quaternion(-0.19914392f,0.49827912f,0.13383924f,0.83315466f)),
            new Pose(49, new Quaternion(-0.36771645f,0.80074351f,0.40574467f,-0.24282856f), new Quaternion(0.27586519f,0.04282223f,-0.09569502f,0.95546173f), new Quaternion(-0.18362799f,0.49843319f,0.14693777f,0.83441860f)),
            new Pose(50, new Quaternion(-0.37022326f,0.78026024f,0.43341656f,-0.25744666f), new Quaternion(0.28760595f,0.01142973f,-0.10228066f,0.95220315f), new Quaternion(-0.16669000f,0.49858417f,0.15672226f,0.83610191f)),
            new Pose(51, new Quaternion(-0.36463301f,0.77186586f,0.45660519f,-0.25055451f), new Quaternion(0.29184286f,0.00280897f,-0.11888401f,0.94904502f), new Quaternion(-0.17848639f,0.49949349f,0.13471100f,0.83695986f)),
        };
        // Close the elbow, cut on the retreat, leave a high guard on the way out.
        static readonly Pose[] back =
        {
            new Pose(0, new Quaternion(-0.16327885f,0.91211618f,0.36653067f,-0.08390092f), new Quaternion(0.32006716f,0.18507519f,-0.06246505f,0.92703954f), new Quaternion(-0.15838556f,0.49723392f,0.17908573f,0.83402682f)),
            new Pose(1, new Quaternion(-0.16138445f,0.93162042f,0.32178811f,-0.04990848f), new Quaternion(0.26404920f,0.20374376f,-0.04714589f,0.94156453f), new Quaternion(-0.10606219f,0.51955469f,0.16620773f,0.83137761f)),
            new Pose(2, new Quaternion(-0.14700546f,0.93190888f,0.33079167f,-0.02263002f), new Quaternion(0.26500489f,0.23213757f,-0.03909073f,0.93507030f), new Quaternion(-0.03608178f,0.54133208f,0.16520238f,0.82362968f)),
            new Pose(3, new Quaternion(-0.17373737f,0.92083778f,0.34375515f,-0.06087285f), new Quaternion(0.26748513f,0.24303311f,-0.03623093f,0.93170485f), new Quaternion(-0.01068406f,0.55481437f,0.16377500f,0.81562529f)),
            new Pose(4, new Quaternion(-0.18413191f,0.91751733f,0.31796684f,-0.15216594f), new Quaternion(0.25641977f,0.23266605f,-0.03781132f,0.93738237f), new Quaternion(0.01380498f,0.54679509f,0.12578333f,0.82764914f)),
            new Pose(5, new Quaternion(-0.18709850f,0.90051749f,0.30109919f,-0.25179691f), new Quaternion(0.26309519f,0.21561671f,-0.04355720f,0.93935783f), new Quaternion(0.02557382f,0.53302600f,0.09894379f,0.83990439f)),
            new Pose(6, new Quaternion(-0.19343835f,0.87982232f,0.28242522f,-0.32974276f), new Quaternion(0.26948639f,0.19792613f,-0.04973707f,0.94113153f), new Quaternion(0.02141207f,0.51957168f,0.08360282f,0.85005727f)),
            new Pose(7, new Quaternion(-0.19789249f,0.86459240f,0.26853245f,-0.37577768f), new Quaternion(0.27973987f,0.18127079f,-0.05656299f,0.94110952f), new Quaternion(0.01618376f,0.50702287f,0.07806766f,0.85823734f)),
            new Pose(8, new Quaternion(-0.19656398f,0.86681875f,0.25566516f,-0.38029356f), new Quaternion(0.28930584f,0.16832604f,-0.06246366f,0.94024825f), new Quaternion(0.01618916f,0.49590651f,0.07937304f,0.86458925f)),
            new Pose(9, new Quaternion(-0.18979400f,0.88745265f,0.24507326f,-0.34109400f), new Quaternion(0.29335422f,0.16247303f,-0.06517192f,0.93983958f), new Quaternion(0.01941538f,0.48817406f,0.08578801f,0.86830268f)),
            new Pose(10, new Quaternion(-0.18045638f,0.91562956f,0.24205624f,-0.26545580f), new Quaternion(0.28990124f,0.16639760f,-0.06320203f,0.94035877f), new Quaternion(0.01818638f,0.48635942f,0.09819546f,0.86803308f)),
            new Pose(11, new Quaternion(-0.17701485f,0.93758490f,0.25029857f,-0.16416735f), new Quaternion(0.27667121f,0.18208066f,-0.05574895f,0.94190856f), new Quaternion(0.00288278f,0.49367085f,0.11944504f,0.86140215f)),
            new Pose(12, new Quaternion(-0.17995650f,0.94225596f,0.27761257f,-0.05196763f), new Quaternion(0.25838605f,0.20622310f,-0.04553130f,0.94267470f), new Quaternion(-0.02724178f,0.50828995f,0.15072027f,0.84745656f)),
            new Pose(13, new Quaternion(-0.18483638f,0.92463367f,0.32838477f,0.05524075f), new Quaternion(0.24101237f,0.22873371f,-0.03684405f,0.94246297f), new Quaternion(-0.06632824f,0.52146155f,0.18843858f,0.82955971f)),
            new Pose(14, new Quaternion(-0.18533310f,0.88777832f,0.39757978f,0.13939733f), new Quaternion(0.22596497f,0.23680161f,-0.03278819f,0.94434621f), new Quaternion(-0.10243688f,0.52301261f,0.21944099f,0.81719651f)),
            new Pose(15, new Quaternion(-0.17055089f,0.84855648f,0.46793271f,0.17861489f), new Quaternion(0.20997903f,0.22507364f,-0.03331951f,0.95086301f), new Quaternion(-0.11141145f,0.51307682f,0.21866745f,0.82251092f)),
            new Pose(16, new Quaternion(-0.16503995f,0.82342877f,0.51282186f,0.17815895f), new Quaternion(0.20529929f,0.20520199f,-0.03702034f,0.95622897f), new Quaternion(-0.12688665f,0.49823189f,0.21741983f,0.82969475f)),
            new Pose(17, new Quaternion(-0.15914091f,0.81985655f,0.52280871f,0.17082291f), new Quaternion(0.20400756f,0.19058644f,-0.04001727f,0.95940416f), new Quaternion(-0.13252068f,0.48579650f,0.21261054f,0.83739882f)),
            new Pose(18, new Quaternion(-0.15608592f,0.81969676f,0.52440607f,0.16950720f), new Quaternion(0.20445348f,0.18706182f,-0.04087906f,0.95996643f), new Quaternion(-0.13468459f,0.48070661f,0.21118857f,0.84034553f)),
            new Pose(19, new Quaternion(-0.16079250f,0.82966974f,0.50769335f,0.16745554f), new Quaternion(0.21176986f,0.18698124f,-0.04229044f,0.95833348f), new Quaternion(-0.12680332f,0.47573909f,0.20911747f,0.84490421f)),
            new Pose(20, new Quaternion(-0.18310944f,0.84145127f,0.46981952f,0.19416568f), new Quaternion(0.24784369f,0.20101094f,-0.04524228f,0.94663681f), new Quaternion(-0.12107368f,0.48183149f,0.21454521f,0.84092208f)),
            new Pose(21, new Quaternion(-0.20924013f,0.83925795f,0.45216763f,0.21773630f), new Quaternion(0.32998930f,0.20790267f,-0.05430326f,0.91920329f), new Quaternion(-0.12488332f,0.48296319f,0.21790113f,0.83885029f)),
            new Pose(22, new Quaternion(-0.22551723f,0.82407972f,0.46348296f,0.23498542f), new Quaternion(0.40773205f,0.21068375f,-0.06279371f,0.88624144f), new Quaternion(-0.12876226f,0.47907223f,0.21701675f,0.84072219f)),
            new Pose(23, new Quaternion(-0.22824564f,0.81980828f,0.47225088f,0.22977689f), new Quaternion(0.43388961f,0.20683857f,-0.06845823f,0.87422599f), new Quaternion(-0.12754562f,0.45623910f,0.20524691f,0.85641795f)),
            new Pose(24, new Quaternion(-0.23268537f,0.83628774f,0.45651308f,0.19513108f), new Quaternion(0.40617115f,0.19973082f,-0.06918089f,0.88901440f), new Quaternion(-0.12966913f,0.41129160f,0.18682229f,0.88267920f)),
            new Pose(25, new Quaternion(-0.24565679f,0.85832500f,0.43249558f,0.12600998f), new Quaternion(0.35969636f,0.19107997f,-0.06657334f,0.91086495f), new Quaternion(-0.12945243f,0.34755342f,0.16451986f,0.91399229f)),
            new Pose(26, new Quaternion(-0.26807281f,0.87511153f,0.40157928f,0.03241691f), new Quaternion(0.31414148f,0.18277395f,-0.06225418f,0.92953388f), new Quaternion(-0.12756367f,0.27258797f,0.13724921f,0.94370862f)),
            new Pose(27, new Quaternion(-0.29339710f,0.87925338f,0.36804854f,-0.07329331f), new Quaternion(0.28624701f,0.17690607f,-0.05913884f,0.93982418f), new Quaternion(-0.12693524f,0.19316329f,0.10752796f,0.96696077f)),
            new Pose(28, new Quaternion(-0.31297504f,0.86966143f,0.33617842f,-0.18088586f), new Quaternion(0.28220140f,0.17508377f,-0.05894400f,0.94139983f), new Quaternion(-0.12814668f,0.11394886f,0.07880773f,0.98203026f)),
            new Pose(29, new Quaternion(-0.32099720f,0.84917904f,0.30877004f,-0.28375486f), new Quaternion(0.29999665f,0.17798231f,-0.06135015f,0.93517938f), new Quaternion(-0.12892636f,0.03792181f,0.05421553f,0.98944460f)),
            new Pose(30, new Quaternion(-0.31673709f,0.82165025f,0.28580080f,-0.37800316f), new Quaternion(0.33253950f,0.18496892f,-0.06461256f,0.92251244f), new Quaternion(-0.12696107f,-0.03290286f,0.03465193f,0.99075604f)),
            new Pose(31, new Quaternion(-0.30392599f,0.79053935f,0.26433468f,-0.46130651f), new Quaternion(0.37095371f,0.19407646f,-0.06700187f,0.90567015f), new Quaternion(-0.12195325f,-0.09732064f,0.01844880f,0.98758075f)),
            new Pose(32, new Quaternion(-0.28730957f,0.75891860f,0.24042032f,-0.53262918f), new Quaternion(0.40726909f,0.20281399f,-0.06791136f,0.88791127f), new Quaternion(-0.11438302f,-0.15521913f,0.00315244f,0.98123066f)),
            new Pose(33, new Quaternion(-0.27076257f,0.72856353f,0.21255636f,-0.59220150f), new Quaternion(0.43736199f,0.20970002f,-0.06778134f,0.87186357f), new Quaternion(-0.10494736f,-0.20703869f,-0.01189880f,0.97261475f)),
            new Pose(34, new Quaternion(-0.25710174f,0.70073994f,0.17954738f,-0.64080026f), new Quaternion(0.45863609f,0.21422057f,-0.06725652f,0.85979012f), new Quaternion(-0.09501444f,-0.25432691f,-0.02630138f,0.96208020f)),
            new Pose(35, new Quaternion(0.24561379f,-0.67475718f,-0.14496346f,0.68070714f), new Quaternion(0.47415432f,0.21727008f,-0.06667709f,0.85060306f), new Quaternion(-0.08556668f,-0.29801544f,-0.03871903f,0.94992946f)),
            new Pose(36, new Quaternion(0.23668487f,-0.65060705f,-0.11075103f,0.71303923f), new Quaternion(0.48407128f,0.21910699f,-0.06621955f,0.84456030f), new Quaternion(-0.07764456f,-0.33814034f,-0.04838948f,0.93663808f)),
            new Pose(37, new Quaternion(0.23012663f,-0.62833043f,-0.08024844f,0.73878467f), new Quaternion(0.49060403f,0.21956248f,-0.06629579f,0.84065740f), new Quaternion(-0.07299952f,-0.37328598f,-0.05448124f,0.92323369f)),
            new Pose(38, new Quaternion(0.22551418f,-0.60874374f,-0.05385765f,0.75873168f), new Quaternion(0.49252760f,0.21865488f,-0.06692612f,0.83971870f), new Quaternion(-0.07095958f,-0.40407235f,-0.05807465f,0.91011956f)),
            new Pose(39, new Quaternion(0.22482845f,-0.59296341f,-0.03108235f,0.77258038f), new Quaternion(0.48712934f,0.21584044f,-0.06828620f,0.84347786f), new Quaternion(-0.07216370f,-0.43012685f,-0.05969774f,0.89789725f)),
            new Pose(40, new Quaternion(0.22521109f,-0.58251496f,-0.01264872f,0.78089455f), new Quaternion(0.47325200f,0.21003316f,-0.07068037f,0.85259774f), new Quaternion(-0.07552392f,-0.45043743f,-0.05843720f,0.88768652f)),
            new Pose(41, new Quaternion(0.23058294f,-0.57579875f,0.00446645f,0.78438980f), new Quaternion(0.44746242f,0.20171886f,-0.07289986f,0.86820072f), new Quaternion(-0.08159166f,-0.46653973f,-0.05618965f,0.87893470f)),
            new Pose(42, new Quaternion(0.23827898f,-0.57083160f,0.02089829f,0.78545380f), new Quaternion(0.41279753f,0.19098653f,-0.07418837f,0.88747869f), new Quaternion(-0.09027782f,-0.47933041f,-0.05307744f,0.87136391f)),
            new Pose(43, new Quaternion(0.24791160f,-0.56542069f,0.03745651f,0.78577115f), new Quaternion(0.37317390f,0.17775307f,-0.07423989f,0.90754257f), new Quaternion(-0.10313660f,-0.48880034f,-0.04823977f,0.86493352f)),
            new Pose(44, new Quaternion(0.25848137f,-0.55825362f,0.05528226f,0.78643763f), new Quaternion(0.33243562f,0.16270910f,-0.07290152f,0.92611969f), new Quaternion(-0.12016545f,-0.49548873f,-0.04193920f,0.85923936f)),
            new Pose(45, new Quaternion(0.26763031f,-0.54981791f,0.07482198f,0.78770296f), new Quaternion(0.29529513f,0.14658746f,-0.07080277f,0.94143500f), new Quaternion(-0.14094606f,-0.49915855f,-0.03431630f,0.85428177f)),
            new Pose(46, new Quaternion(0.27773133f,-0.54081887f,0.09842762f,0.78784025f), new Quaternion(0.26275801f,0.13002653f,-0.06829156f,0.95361816f), new Quaternion(-0.16660704f,-0.49931650f,-0.02670611f,0.84983052f)),
            new Pose(47, new Quaternion(0.28473524f,-0.53268055f,0.12185873f,0.78760886f), new Quaternion(0.23904119f,0.11626292f,-0.06602523f,0.96176032f), new Quaternion(-0.19163961f,-0.49594435f,-0.01816667f,0.84674875f)),
            new Pose(48, new Quaternion(0.28706120f,-0.52722183f,0.14127677f,0.78719368f), new Quaternion(0.22614884f,0.10912842f,-0.06436328f,0.96581834f), new Quaternion(-0.21046329f,-0.48984469f,-0.00914207f,0.84597506f)),
            new Pose(49, new Quaternion(0.28415287f,-0.52670875f,0.15277393f,0.78644463f), new Quaternion(0.22473318f,0.11229490f,-0.06317776f,0.96586408f), new Quaternion(-0.21841567f,-0.48159362f,-0.00080071f,0.84874115f)),
            new Pose(50, new Quaternion(0.28114000f,-0.52561100f,0.16564900f,0.78565500f), new Quaternion(0.22508748f,0.11775982f,-0.06190400f,0.96521301f), new Quaternion(-0.22259239f,-0.47282222f,0.00883351f,0.85253372f)),
        };
        static readonly Pose[] cross =
        {
            new Pose(0, new Quaternion(0.074259f,0.93679f,0.262322f,-0.219311f), new Quaternion(0.679991f,0.188415f,-0.087512f,0.703174f), new Quaternion(-0.191482f,0.031695f,-0.018346f,0.980813f)),
            new Pose(1, new Quaternion(0.218539f,0.840779f,0.120719f,-0.480373f), new Quaternion(0.664089f,0.085039f,-0.185305f,0.719316f), new Quaternion(-0.190924f,-0.116613f,-0.010376f,0.974598f)),
            new Pose(2, new Quaternion(-0.149009f,-0.621385f,0.015423f,0.769051f), new Quaternion(0.569124f,-0.010366f,-0.242627f,0.785571f), new Quaternion(-0.151725f,-0.2525f,0.05503f,0.954041f)),
            new Pose(3, new Quaternion(0.006357f,-0.514886f,-0.079067f,0.853581f), new Quaternion(0.559404f,-0.014031f,-0.241465f,0.792821f), new Quaternion(-0.124821f,-0.284515f,0.105694f,0.944616f)),
            new Pose(4, new Quaternion(0.046154f,-0.595638f,-0.1773f,0.78208f), new Quaternion(0.576533f,0.020667f,-0.219336f,0.786813f), new Quaternion(-0.159075f,-0.261238f,0.069347f,0.949548f)),
            new Pose(5, new Quaternion(0.056043f,-0.652419f,-0.209442f,0.726183f), new Quaternion(0.613362f,0.040924f,-0.214171f,0.759106f), new Quaternion(-0.203736f,-0.255326f,0.06565f,0.942863f)),
            new Pose(6, new Quaternion(0.063244f,-0.697035f,-0.214344f,0.681321f), new Quaternion(0.633333f,0.042136f,-0.219056f,0.741032f), new Quaternion(-0.224027f,-0.259956f,0.053603f,0.937743f)),
            new Pose(7, new Quaternion(0.072071f,-0.726754f,-0.205557f,0.651445f), new Quaternion(0.642811f,0.024899f,-0.238718f,0.727453f), new Quaternion(-0.227461f,-0.264811f,0.045666f,0.935976f)),
            new Pose(8, new Quaternion(0.077818f,-0.744606f,-0.17772f,0.638688f), new Quaternion(0.634273f,-0.022859f,-0.28484f,0.71836f), new Quaternion(-0.216646f,-0.260666f,0.064909f,0.938565f)),
            new Pose(9, new Quaternion(0.09306f,-0.739391f,-0.138041f,0.652369f), new Quaternion(0.599297f,-0.081421f,-0.328616f,0.725414f), new Quaternion(-0.218366f,-0.235235f,0.097963f,0.942011f)),
            new Pose(10, new Quaternion(-0.125906f,0.726407f,0.103964f,-0.667587f), new Quaternion(0.541483f,-0.135775f,-0.345453f,0.754337f), new Quaternion(-0.202018f,-0.222466f,0.126181f,0.945397f)),
            new Pose(11, new Quaternion(-0.163484f,0.715791f,0.090547f,-0.672843f), new Quaternion(0.485524f,-0.173794f,-0.337152f,0.787649f), new Quaternion(-0.197794f,-0.210404f,0.138279f,0.947357f)),
            new Pose(12, new Quaternion(-0.170199f,0.706082f,0.088831f,-0.681608f), new Quaternion(0.443188f,-0.199455f,-0.323612f,0.811836f), new Quaternion(-0.203386f,-0.205093f,0.138909f,0.947246f)),
            new Pose(13, new Quaternion(-0.204714f,0.70959f,0.08074f,-0.669369f), new Quaternion(0.421936f,-0.191241f,-0.298077f,0.834594f), new Quaternion(-0.221811f,-0.23438f,0.069147f,0.943973f)),
            new Pose(14, new Quaternion(-0.214936f,0.719887f,0.09751f,-0.652731f), new Quaternion(0.424455f,-0.165207f,-0.279815f,0.845132f), new Quaternion(-0.229585f,-0.237112f,0.01927f,0.943767f)),
            new Pose(15, new Quaternion(-0.216401f,0.746255f,0.132111f,-0.615483f), new Quaternion(0.431805f,-0.135875f,-0.263537f,0.851839f), new Quaternion(-0.233678f,-0.206486f,0.000431f,0.950136f)),
            new Pose(16, new Quaternion(-0.197827f,0.762151f,0.177293f,-0.590387f), new Quaternion(0.46563f,-0.099553f,-0.259056f,0.840338f), new Quaternion(-0.227625f,-0.14395f,0.000194f,0.96305f)),
            new Pose(17, new Quaternion(-0.194442f,0.810106f,0.237756f,-0.499393f), new Quaternion(0.468503f,-0.036334f,-0.216127f,0.855847f), new Quaternion(-0.224277f,-0.00637f,0.001432f,0.974504f)),
            new Pose(18, new Quaternion(-0.176257f,0.855914f,0.321932f,-0.364286f), new Quaternion(0.4787f,0.045957f,-0.167422f,0.860642f), new Quaternion(-0.221071f,0.176342f,0.005635f,0.959166f)),
            new Pose(19, new Quaternion(-0.128394f,0.865096f,0.428243f,-0.227449f), new Quaternion(0.498647f,0.126178f,-0.123189f,0.848678f), new Quaternion(-0.221225f,0.353968f,0.009148f,0.90867f)),
            new Pose(20, new Quaternion(-0.052287f,0.827546f,0.548537f,-0.107428f), new Quaternion(0.47647f,0.19359f,-0.080238f,0.853851f), new Quaternion(-0.219805f,0.509633f,0.005727f,0.831822f)),
        };
        // The linked turn starts at the cross follow-through. Carry the hilt
        // under the opposing guard, keeping the elbow supple as the torso turns.
        // Clear the rising knee on the far side, then return to the regular
        // finisher at its original contact on age 16.
        // Turn the hips into the long diagonal. The elbow leads the grip out of the low pass.
        static readonly Pose[] crossTurn =
        {
            new Pose(0, new Quaternion(-0.08738805f,0.85879140f,0.44921331f,-0.23032164f), new Quaternion(0.42890518f,0.12376226f,-0.11037975f,0.88799750f), new Quaternion(-0.20972122f,0.50651105f,0.09937754f,0.83041416f)),
            new Pose(1, new Quaternion(-0.12439416f,0.87221263f,0.38591161f,-0.27357532f), new Quaternion(0.34862929f,0.06872818f,-0.11449803f,0.92769837f), new Quaternion(-0.13007479f,0.54890428f,0.15797255f,0.81045007f)),
            new Pose(2, new Quaternion(-0.16217414f,0.88824097f,0.37089877f,-0.21716729f), new Quaternion(0.30068723f,0.10440744f,-0.08709430f,0.94398139f), new Quaternion(0.02219153f,0.58131587f,0.21075605f,0.78559613f)),
            new Pose(3, new Quaternion(-0.15333670f,0.90081175f,0.39360513f,-0.10050400f), new Quaternion(0.26878192f,0.18388234f,-0.05430763f,0.94392492f), new Quaternion(0.18303081f,0.59207325f,0.18185734f,0.76346375f)),
            new Pose(4, new Quaternion(-0.06879358f,0.87445560f,0.47451040f,0.07372063f), new Quaternion(0.17864422f,0.28073945f,-0.01817990f,0.94283673f), new Quaternion(0.24864828f,0.66980345f,0.07489514f,0.69564940f)),
            new Pose(5, new Quaternion(0.02475193f,0.79949842f,0.57195629f,0.18181207f), new Quaternion(0.19610838f,0.28065921f,-0.01956880f,0.93935562f), new Quaternion(0.26061096f,0.75667830f,0.00709441f,0.59955779f)),
            new Pose(6, new Quaternion(0.15081515f,0.66559109f,0.67127775f,0.28918762f), new Quaternion(0.21233939f,0.28194344f,-0.02067038f,0.93541040f), new Quaternion(0.25865505f,0.84189146f,-0.03603306f,0.47224777f)),
            new Pose(7, new Quaternion(0.13335983f,0.58955548f,0.74807434f,0.27390559f), new Quaternion(0.22508852f,0.26793067f,-0.02509810f,0.93643921f), new Quaternion(0.25260108f,0.83254161f,-0.00048541f,0.49301819f)),
            new Pose(8, new Quaternion(0.05540905f,0.55683988f,0.79108169f,0.24708086f), new Quaternion(0.21899384f,0.26821594f,-0.02444062f,0.93781905f), new Quaternion(0.24460345f,0.78398617f,0.05690648f,0.56771162f)),
            new Pose(9, new Quaternion(-0.07240935f,0.53262845f,0.81812894f,0.20427642f), new Quaternion(0.25631399f,0.25513486f,-0.03159396f,0.93177849f), new Quaternion(0.21617731f,0.71102535f,0.12847446f,0.65666174f)),
            new Pose(10, new Quaternion(-0.18905443f,0.49650864f,0.82870886f,0.17600915f), new Quaternion(0.33663956f,0.24935811f,-0.04118677f,0.90708213f), new Quaternion(0.16203156f,0.64849138f,0.19081093f,0.71888517f)),
            new Pose(11, new Quaternion(-0.25538734f,0.46068038f,0.82985153f,0.18411229f), new Quaternion(0.40176305f,0.24644266f,-0.04719349f,0.88069588f), new Quaternion(0.11093064f,0.62467655f,0.22360919f,0.73991387f)),
            new Pose(12, new Quaternion(-0.27690708f,0.41935756f,0.83794398f,0.21286520f), new Quaternion(0.44288762f,0.24594643f,-0.04951632f,0.86076074f), new Quaternion(0.06983853f,0.62600847f,0.22657221f,0.74290041f)),
            new Pose(13, new Quaternion(-0.27107218f,0.40045134f,0.84602919f,0.22448431f), new Quaternion(0.44776570f,0.24398500f,-0.05077488f,0.85871946f), new Quaternion(0.04047827f,0.61077071f,0.22717602f,0.75743759f)),
            new Pose(14, new Quaternion(-0.25361646f,0.40153358f,0.84876448f,0.23248298f), new Quaternion(0.40882947f,0.24476492f,-0.04841416f,0.87784091f), new Quaternion(0.01190262f,0.58834502f,0.22908083f,0.77539050f)),
            new Pose(15, new Quaternion(-0.24032851f,0.42407672f,0.83507504f,0.25505061f), new Quaternion(0.33895861f,0.24939700f,-0.04129410f,0.90620251f), new Quaternion(-0.03519936f,0.57260635f,0.22375613f,0.78791889f)),
        };

        // The second swing tips the torso under the high shoulder. Guide
        // the display socket along its clavicle sphere without shifting the
        // blade. X/Y are the local rotation vector about X/Z in degrees.
        // Z is the elbow plane turn around the shoulder-to-wrist direction.
        static readonly Vector3[] shoulderArc =
        {
            // Linked Cross, ages 3 through 20. A freeze repeats the same key.
            new Vector3(-0.388f, 11.143f, 2.627f),
            new Vector3(-3.027f, 19.964f, 7.753f),
            new Vector3(-13.821f, 24.393f, 10.447f),
            new Vector3(-20.215f, 32.533f, 6.692f),
            new Vector3(-18.869f, 36.640f, -8.182f),
            new Vector3(-14.157f, 37.090f, -22.519f),
            new Vector3(-13.410f, 36.942f, -27.654f),
            new Vector3(-16.118f, 36.653f, -24.334f),
            new Vector3(-11.482f, 35.537f, -17.146f),
            new Vector3(-8.813f, 34.141f, -8.506f),
            new Vector3(-13.277f, 32.616f, -0.710f),
            new Vector3(-12.166f, 31.516f, 8.537f),
            new Vector3(-12.257f, 29.626f, 21.425f),
            new Vector3(-17.396f, 27.666f, 31.647f),
            new Vector3(-12.265f, 27.259f, 21.344f),
            new Vector3(-9.882f, 23.546f, 13.880f),
            new Vector3(1.143f, 21.592f, 13.800f),
            new Vector3(3.426f, 26.036f, 0.911f),
            // The next three keys let the shoulder rise into the finisher.
            new Vector3(-2.469f, 19.224f, -0.187f),
            new Vector3(-1.950f, 12.326f, 0.635f),
            new Vector3(-1.048f, 4.550f, 0.954f),
        };

        internal static Vector3 LinkedShoulder(bool nextCut, int age)
        {
            if (nextCut) return age >= 0 && age < 3 ? shoulderArc[18 + age] : Vector3.zero;
            if (age < 3 || age >= 25) return Vector3.zero;
            if (age <= 20) return shoulderArc[age - 3];
            // No third input. Ease out on the second cut's own recovery.
            return shoulderArc[17] * Mathf.SmoothStep(1f, 0f, (age - 20f) / 5f);
        }

        // Roll the grip about the guard-to-tip line as the left sleeve passes.
        // The second column distributes that turn along the radius and ulna.
        // Both columns are in degrees, indexed from the second strike's impact.
        static readonly Vector2[] linkedRoll =
        {
            new Vector2(0f, 0.476f),
            new Vector2(0f, 0.640f),
            new Vector2(-3f, 0.214f),
            new Vector2(-11f, -1.500f),
            new Vector2(-21f, -3.863f),
            new Vector2(-24f, -5.549f),
            new Vector2(-25f, -4.672f),
            new Vector2(-23f, -4.653f),
            new Vector2(-10f, 1.780f),
            // The last two forearm samples carry into the lift.
            new Vector2(0f, 2.390f),
            new Vector2(0f, 1.393f),
        };

        internal static Vector2 LinkedRoll(bool lift, int age)
        {
            if (lift) return age >= 0 && age < 2 ? linkedRoll[9 + age] : Vector2.zero;
            if (age < 12 || age > 22) return Vector2.zero;
            if (age <= 20) return linkedRoll[age - 12];
            return linkedRoll[8] * Mathf.SmoothStep(1f, 0f, (age - 20f) / 3f);
        }

        // Keep the free elbow ahead of the guard, then unwind through the lift.
        internal static float FreeElbowLead(int age)
        {
            return age switch
            {
                15 => .05f, 16 => .23f, 17 => .55f, 18 => .85f,
                19 => 1f, 20 => .60f, 21 => .18f, _ => 0f
            };
        }

        internal static Vector3 FreeShoulderArc(Vector3 socket, int age, float retract)
        {
            // Steer around the resting socket, retaining the clavicle length.
            float turn = age switch { 18 => 21f, 19 => 16f, 20 => 8f, _ => retract };
            float arc = age switch
            {
                16 => -3f, 17 => -10f, 18 => -28f, 19 => -66f, 20 => -46f, _ => 0f
            };
            return Quaternion.AngleAxis(arc, socket) * (Quaternion.AngleAxis(turn, Vector3.right) * socket);
        }

        // Eight authored joint samples for an already buffered three-cut
        // chain. Keep the palm ahead of the waist while the torso passes
        // behind it. Indices 0-1 are the recovery, 2-7 the following lift.
        static readonly Pose[] lowPass =
        {
            new Pose(19, new Quaternion(-0.26038945f,0.84690907f,0.41540975f,-0.20585698f), new Quaternion(0.30524984f,0.14440819f,-0.09395728f,0.93655797f), new Quaternion(-0.06501230f,0.28443287f,0.23593868f,0.92693273f)),
            new Pose(20, new Quaternion(-0.25161148f,0.84918061f,0.40590579f,-0.22544278f), new Quaternion(0.29260914f,0.04989801f,-0.11940535f,0.94743466f), new Quaternion(-0.15115901f,0.40729794f,0.18507523f,0.88147972f)),
            new Pose(0, new Quaternion(-0.24421301f,0.83022532f,0.36056738f,-0.34796132f), new Quaternion(0.32218366f,-0.02555677f,-0.11771936f,0.93898173f), new Quaternion(-0.21397515f,0.44325340f,0.10137503f,0.86456010f)),
            new Pose(1, new Quaternion(-0.21459563f,0.84784143f,0.33332826f,-0.35214470f), new Quaternion(0.37691654f,0.00895271f,-0.12217625f,0.91811042f), new Quaternion(-0.19421989f,0.48114694f,0.14817348f,0.84191501f)),
            new Pose(2, new Quaternion(-0.20449773f,0.88313842f,0.34810457f,-0.23889415f), new Quaternion(0.34588160f,0.10923502f,-0.08173165f,0.92830683f), new Quaternion(-0.01130019f,0.51186721f,0.20356066f,0.83452221f)),
            new Pose(3, new Quaternion(-0.16799511f,0.90748108f,0.37142461f,-0.10148642f), new Quaternion(0.24716244f,0.17505740f,-0.07104556f,0.95037791f), new Quaternion(0.16645636f,0.56114693f,0.16203438f,0.79445029f)),
            new Pose(4, new Quaternion(-0.07097785f,0.89101833f,0.44355627f,0.06562257f), new Quaternion(0.16922896f,0.27946295f,-0.06550974f,0.94285232f), new Quaternion(0.21282846f,0.66588510f,0.03585505f,0.71415369f)),
            new Pose(5, new Quaternion(0.04547140f,0.80439639f,0.55952593f,0.19444672f), new Quaternion(0.17559952f,0.27936098f,-0.04819425f,0.94276167f), new Quaternion(0.25625739f,0.77280315f,-0.01049385f,0.58051470f)),
        };

        static readonly Vector2[] lowPassSocket =
        {
            new Vector2(-7.24005f, 26.77164f),
            new Vector2(-11.06852f, 23.88074f),
            new Vector2(-12.79347f, 15.94998f),
            new Vector2(-4.74033f, 5.62247f),
            new Vector2(-0.66611f, 3.65093f),
            new Vector2(-3.22195f, 2.52456f),
            new Vector2(-4.32953f, 1.20174f),
            new Vector2(-0.85008f, -0.98788f),
        };

        internal static bool TryLowPass(bool lifting, int age, out Pose pose, out Vector2 socket)
        {
            int i = lifting ? age + 2 : age - 19;
            if (age >= 0 && i >= 0 && i < (lifting ? lowPass.Length : 2))
            {
                pose = lowPass[i];
                socket = lowPassSocket[i];
                return true;
            }
            pose = default;
            socket = default;
            return false;
        }

        internal static int TurnTicks => crossTurn.Length;

        internal static Pose TurnFromCross(Pose origin, int age)
        {
            var pose = crossTurn[age];
            if (age >= 5) return pose;
            // The input buffer can catch a slightly different exit pose. Fade
            // only that offset, preserving the shaped path of all three joints.
            var exit = Sample(MoveId.Cross, 20, 0f, 0f, 0f);
            float keep = Mathf.SmoothStep(1f, 0f, (age + 1f) / 6f);
            Quaternion Carry(Quaternion from, Quaternion reference, Quaternion target) =>
                Quaternion.Slerp(Quaternion.identity, from * Quaternion.Inverse(reference), keep) * target;
            return new Pose(age, Carry(origin.arm, exit.arm, pose.arm),
                Carry(origin.elbow, exit.elbow, pose.elbow), Carry(origin.wrist, exit.wrist, pose.wrist));
        }

        // After impact let the point fall away, then lead back with the elbow.
        static readonly Pose[] finish =
        {
            new Pose(0, new Quaternion(0.112463f,-0.514723f,-0.000876f,0.849948f), new Quaternion(0.359455f,-0.117082f,-0.205221f,0.902756f), new Quaternion(-0.20301f,-0.121302f,0.088751f,0.967572f)),
            new Pose(1, new Quaternion(0.065167f,-0.668158f,-0.007734f,0.74112f), new Quaternion(0.358836f,-0.018919f,-0.156111f,0.920059f), new Quaternion(-0.190842f,-0.003083f,0.084738f,0.977952f)),
            new Pose(2, new Quaternion(-0.026976f,0.850572f,0.005559f,-0.525136f), new Quaternion(0.411878f,0.091842f,-0.121973f,0.898356f), new Quaternion(-0.184531f,0.127465f,0.060042f,0.972675f)),
            new Pose(3, new Quaternion(-0.033285f,0.936594f,0.051645f,-0.344987f), new Quaternion(0.515451f,0.156261f,-0.107144f,0.835711f), new Quaternion(-0.169268f,0.248371f,0.051194f,0.952386f)),
            new Pose(4, new Quaternion(-0.091282f,0.942138f,0.171731f,-0.273042f), new Quaternion(0.616147f,0.178921f,-0.098659f,0.760669f), new Quaternion(-0.13577f,0.362563f,0.073609f,0.919074f)),
            new Pose(5, new Quaternion(0.0420814f,0.9475341f,0.2928353f,-0.1210610f), new Quaternion(0.6768540f,0.1532466f,-0.1211619f,0.7097211f), new Quaternion(-0.0047819f,0.4197717f,0.0685487f,0.9050248f)),
            new Pose(6, new Quaternion(-0.0475898f,0.9480437f,0.3107634f,0.0487277f), new Quaternion(0.7266830f,0.1396074f,-0.1330865f,0.6593403f), new Quaternion(0.0490441f,0.4774568f,-0.0239305f,0.8769589f)),
            new Pose(7, new Quaternion(-0.1235358f,0.9466041f,0.2797366f,0.1021128f), new Quaternion(0.7365941f,0.1351472f,-0.1372939f,0.6483169f), new Quaternion(0.0472148f,0.4848119f,-0.0566016f,0.8715070f)),
            new Pose(8, new Quaternion(-0.1198253f,0.9606416f,0.2501409f,0.0154619f), new Quaternion(0.7371199f,0.1359419f,-0.1363626f,0.6477493f), new Quaternion(0.0011799f,0.4953308f,-0.0328762f,0.8680813f)),
            new Pose(9, new Quaternion(-0.1561643f,0.9426639f,0.2857905f,-0.0729470f), new Quaternion(0.7359753f,0.1447603f,-0.1266152f,0.6491174f), new Quaternion(-0.1031812f,0.5132786f,0.0036964f,0.8519889f)),
            new Pose(10, new Quaternion(-0.2166257f,0.9131809f,0.3341197f,-0.0868209f), new Quaternion(0.7005943f,0.1610246f,-0.1125431f,0.6859831f), new Quaternion(-0.1534973f,0.5260229f,0.0260346f,0.8360985f)),
            new Pose(11, new Quaternion(-0.2814129f,0.8737449f,0.3857353f,-0.0926555f), new Quaternion(0.6555944f,0.1754280f,-0.1011985f,0.7274475f), new Quaternion(-0.2052940f,0.5326237f,0.0499811f,0.8195537f)),
            new Pose(12, new Quaternion(-0.3316966f,0.8305964f,0.4461858f,0.0317056f), new Quaternion(0.5735270f,0.1995440f,-0.0822566f,0.7902422f), new Quaternion(-0.1950394f,0.5518674f,0.0459683f,0.8094992f)),
            new Pose(13, new Quaternion(-0.3419652f,0.7567479f,0.5335137f,0.1604856f), new Quaternion(0.4758177f,0.2227968f,-0.0636606f,0.8484730f), new Quaternion(-0.16869809f,0.57167194f,0.06483720f,0.80033011f)),
            new Pose(14, new Quaternion(-0.315469f,0.64503f,0.640554f,0.272224f), new Quaternion(0.371004f,0.249785f,-0.043662f,0.89334f), new Quaternion(-0.14383728f,0.58988694f,0.10654952f,0.78739535f)),
            new Pose(15, new Quaternion(-0.272462f,0.523318f,0.742872f,0.316296f), new Quaternion(0.289276f,0.260214f,-0.033215f,0.9206f), new Quaternion(-0.13483268f,0.58770763f,0.15344178f,0.78286366f)),
            new Pose(16, new Quaternion(-0.225872f,0.444714f,0.807857f,0.313971f), new Quaternion(0.249366f,0.262696f,-0.028794f,0.931654f), new Quaternion(-0.14906442f,0.58218255f,0.17253780f,0.78043192f)),
            new Pose(17, new Quaternion(-0.227601f,0.40794f,0.825711f,0.316203f), new Quaternion(0.251964f,0.263157f,-0.028917f,0.93082f), new Quaternion(-0.16048803f,0.58177122f,0.18170832f,0.77638131f)),
            new Pose(18, new Quaternion(-0.25847045f,0.43140971f,0.79922203f,0.32912435f), new Quaternion(0.24787976f,0.24519987f,-0.03335376f,0.93665371f), new Quaternion(-0.11119054f,0.60472016f,0.09532654f,0.78285569f)),
            new Pose(19, new Quaternion(-0.29535340f,0.48003468f,0.74787936f,0.35072715f), new Quaternion(0.23091666f,0.22551794f,-0.03625102f,0.94578275f), new Quaternion(-0.09577755f,0.62133841f,0.00992959f,0.77760314f)),
            new Pose(20, new Quaternion(-0.34576817f,0.53630166f,0.67335192f,0.37339268f), new Quaternion(0.20650042f,0.20603028f,-0.03703959f,0.95579138f), new Quaternion(-0.09636428f,0.63159317f,-0.09589275f,0.76328800f)),
            new Pose(21, new Quaternion(-0.41371097f,0.57724535f,0.57722313f,0.40304403f), new Quaternion(0.17750423f,0.19756205f,-0.03368618f,0.96349713f), new Quaternion(-0.12280815f,0.63394848f,-0.19093534f,0.73930452f)),
            new Pose(22, new Quaternion(-0.46470452f,0.61568506f,0.46047309f,0.43925636f), new Quaternion(0.17528753f,0.20594691f,-0.03170419f,0.96221359f), new Quaternion(-0.12541834f,0.62632498f,-0.22310518f,0.73635001f)),
            new Pose(23, new Quaternion(-0.39897310f,0.69133389f,0.37117400f,0.47445525f), new Quaternion(0.32644556f,0.21397248f,-0.05303985f,0.91914952f), new Quaternion(-0.06657091f,0.60685254f,-0.08616660f,0.78732054f)),
            new Pose(24, new Quaternion(-0.29167919f,0.76007929f,0.37566931f,0.44280390f), new Quaternion(0.38385127f,0.20678682f,-0.06328317f,0.89771524f), new Quaternion(0.00516567f,0.55439841f,0.00812836f,0.83219568f)),
            new Pose(25, new Quaternion(-0.19837828f,0.81335014f,0.37539062f,0.39773044f), new Quaternion(0.35524291f,0.20402504f,-0.06071880f,0.91021398f), new Quaternion(0.03154089f,0.51479855f,0.05652475f,0.85486407f)),
            new Pose(26, new Quaternion(-0.14722531f,0.85338990f,0.34180938f,0.36498867f), new Quaternion(0.30278463f,0.21123783f,-0.05071980f,0.92796958f), new Quaternion(0.02385905f,0.49919957f,0.07576609f,0.86283836f)),
            new Pose(27, new Quaternion(-0.14308028f,0.87407562f,0.29883721f,0.35526916f), new Quaternion(0.25934769f,0.22372230f,-0.04073852f,0.93863064f), new Quaternion(0.00391106f,0.50558272f,0.07932071f,0.85911527f)),
            new Pose(28, new Quaternion(-0.16145205f,0.87659732f,0.27300560f,0.36190926f), new Quaternion(0.25160246f,0.22715039f,-0.03871745f,0.93999993f), new Quaternion(-0.01488576f,0.52324719f,0.06993360f,0.84917612f)),
            new Pose(29, new Quaternion(-0.20740889f,0.86490981f,0.26127092f,0.37503343f), new Quaternion(0.27410789f,0.21796100f,-0.04449237f,0.93561653f), new Quaternion(-0.05352002f,0.54890062f,0.05389145f,0.83242983f)),
            new Pose(30, new Quaternion(-0.27454220f,0.83669594f,0.28117732f,0.38145222f), new Quaternion(0.27717976f,0.19349146f,-0.05236421f,0.93967570f), new Quaternion(-0.13372674f,0.58119905f,0.01104922f,0.80262242f)),
            new Pose(31, new Quaternion(-0.31807623f,0.78293708f,0.39505084f,0.36023863f), new Quaternion(0.17441735f,0.13981214f,-0.04401150f,0.97370126f), new Quaternion(-0.23280897f,0.59944585f,-0.10471584f,0.75861667f)),
            new Pose(32, new Quaternion(-0.28073690f,0.77332318f,0.45984683f,0.33421393f), new Quaternion(0.17376226f,0.11543834f,-0.04849384f,0.97679528f), new Quaternion(-0.23714811f,0.58892770f,-0.09306632f,0.76698344f)),
            new Pose(33, new Quaternion(-0.23308038f,0.78209749f,0.48289239f,0.31750904f), new Quaternion(0.17628937f,0.11735929f,-0.04881556f,0.97609728f), new Quaternion(-0.22244462f,0.56908630f,-0.02879587f,0.79109416f)),
            new Pose(34, new Quaternion(-0.19942359f,0.79127125f,0.48884526f,0.30846449f), new Quaternion(0.17608253f,0.13317879f,-0.04569992f,0.97425349f), new Quaternion(-0.21077460f,0.54868623f,0.03107937f,0.80842536f)),
            new Pose(35, new Quaternion(-0.17864949f,0.79880347f,0.48960629f,0.30047138f), new Quaternion(0.17643593f,0.15561889f,-0.04147585f,0.97104731f), new Quaternion(-0.19962272f,0.53690569f,0.06769601f,0.81688451f)),
            new Pose(36, new Quaternion(-0.16233517f,0.80917911f,0.48748445f,0.28501818f), new Quaternion(0.17758756f,0.17971137f,-0.03711254f,0.96684494f), new Quaternion(-0.16643426f,0.52909497f,0.09777315f,0.82631626f)),
            new Pose(37, new Quaternion(-0.15152533f,0.82166023f,0.48339191f,0.26124088f), new Quaternion(0.17880373f,0.20255561f,-0.03296556f,0.96224411f), new Quaternion(-0.11188836f,0.51715675f,0.13623538f,0.83753795f)),
            new Pose(38, new Quaternion(-0.14985556f,0.83147762f,0.48215348f,0.23176777f), new Quaternion(0.19212144f,0.22141583f,-0.03141763f,0.95555079f), new Quaternion(-0.06153028f,0.50239795f,0.17039095f,0.84544500f)),
            new Pose(39, new Quaternion(-0.15245824f,0.83517130f,0.49063148f,0.19628074f), new Quaternion(0.22910021f,0.23302965f,-0.03413135f,0.94448151f), new Quaternion(-0.02858852f,0.49017172f,0.18915809f,0.85037262f)),
            new Pose(40, new Quaternion(-0.15439853f,0.83453684f,0.50530193f,0.15613878f), new Quaternion(0.28151662f,0.23516737f,-0.04023647f,0.92942225f), new Quaternion(-0.00927248f,0.48217820f,0.19367014f,0.85434775f)),
            new Pose(41, new Quaternion(-0.15339965f,0.83332033f,0.51840645f,0.11532791f), new Quaternion(0.33398882f,0.22841939f,-0.04866338f,0.91318559f), new Quaternion(0.00161458f,0.47701061f,0.18909175f,0.85831380f)),
            new Pose(42, new Quaternion(-0.14759397f,0.83349236f,0.52657348f,0.07891059f), new Quaternion(0.37821988f,0.21626134f,-0.05852213f,0.89819592f), new Quaternion(0.00752668f,0.47289929f,0.18160449f,0.86216554f)),
            new Pose(43, new Quaternion(-0.14814470f,0.83547262f,0.52596425f,0.05831175f), new Quaternion(0.40596167f,0.20887412f,-0.06493271f,0.88732771f), new Quaternion(0.00386662f,0.47456440f,0.17737036f,0.86215627f)),
            new Pose(44, new Quaternion(-0.15824810f,0.84199341f,0.51259789f,0.05699153f), new Quaternion(0.41140708f,0.20921317f,-0.06537106f,0.88470373f), new Quaternion(-0.00879835f,0.48190937f,0.17530023f,0.85846128f)),
            new Pose(45, new Quaternion(-0.16517768f,0.85181142f,0.49299987f,0.06391214f), new Quaternion(0.40159313f,0.21099411f,-0.06346782f,0.88891860f), new Quaternion(-0.02050732f,0.48777601f,0.17150093f,0.85571107f)),
            new Pose(46, new Quaternion(-0.16880359f,0.86494658f,0.46651245f,0.07575554f), new Quaternion(0.37898970f,0.21342432f,-0.05982756f,0.89846398f), new Quaternion(-0.03166040f,0.49213343f,0.16561525f,0.85403389f)),
            new Pose(47, new Quaternion(-0.17665446f,0.87689457f,0.43754955f,0.09164879f), new Quaternion(0.34180407f,0.21752889f,-0.05369300f,0.91267093f), new Quaternion(-0.04602303f,0.49670313f,0.16068594f,0.85167359f)),
            new Pose(48, new Quaternion(-0.19182457f,0.88408606f,0.41206277f,0.10862529f), new Quaternion(0.29319163f,0.22252169f,-0.04569568f,0.92867361f), new Quaternion(-0.06578816f,0.50173783f,0.15848908f,0.84782798f)),
            new Pose(49, new Quaternion(-0.21070413f,0.88712667f,0.39203417f,0.12214435f), new Quaternion(0.24428730f,0.22699258f,-0.03775246f,0.94200469f), new Quaternion(-0.09059600f,0.50687020f,0.15818439f,0.84252755f)),
            new Pose(50, new Quaternion(-0.22159035f,0.89171877f,0.37462791f,0.12405356f), new Quaternion(0.21520348f,0.23257886f,-0.03234534f,0.94791788f), new Quaternion(-0.11619309f,0.51405528f,0.15635716f,0.83534350f)),
            new Pose(51, new Quaternion(-0.20752704f,0.90930915f,0.34522306f,0.10445302f), new Quaternion(0.23127157f,0.24360768f,-0.03178154f,0.94136002f), new Quaternion(-0.13090444f,0.52658792f,0.14946295f,0.82657729f)),
            new Pose(52, new Quaternion(-0.21254196f,0.91054482f,0.34433693f,0.08465298f), new Quaternion(0.23128285f,0.24394384f,-0.03169843f,0.94127300f), new Quaternion(-0.13162570f,0.52662848f,0.14833729f,0.82663968f)),
        };
        // Carry low past the foot and lift as the leg folds.
        static readonly Pose[] kick =
        {
            new Pose(0, new Quaternion(-0.25167001f,0.85789704f,0.28277501f,-0.34743801f), new Quaternion(0.23894720f,0.08046885f,-0.07568110f,0.96472865f), new Quaternion(-0.18089699f,0.13862875f,0.09948574f,0.96858708f)),
            new Pose(1, new Quaternion(-0.28267444f,0.79745491f,0.19144915f,-0.49750181f), new Quaternion(0.24594698f,0.11931768f,-0.06703035f,0.95957298f), new Quaternion(-0.21159171f,-0.01122651f,0.04367078f,0.97631746f)),
            new Pose(2, new Quaternion(-0.30770065f,0.70958475f,0.08999576f,-0.62746359f), new Quaternion(0.26677273f,0.16311031f,-0.05948892f,0.94799178f), new Quaternion(-0.22970032f,-0.16697698f,-0.00610200f,0.95881135f)),
            new Pose(3, new Quaternion(0.30166273f,-0.61165696f,0.03193993f,0.73065395f), new Quaternion(0.28208163f,0.19525209f,-0.05265161f,0.93783494f), new Quaternion(-0.23981839f,-0.32039145f,-0.03480677f,0.91576468f)),
            new Pose(4, new Quaternion(0.26681135f,-0.50139164f,0.15731026f,0.80788094f), new Quaternion(0.28831890f,0.16566676f,-0.06311858f,0.94097969f), new Quaternion(-0.24084486f,-0.39872129f,-0.02495498f,0.88452945f)),
            new Pose(5, new Quaternion(0.17890530f,-0.39834627f,0.27454187f,0.85670293f), new Quaternion(0.38279829f,0.09971403f,-0.11446673f,0.91127380f), new Quaternion(-0.23744061f,-0.46872751f,-0.08902965f,0.84616204f)),
            new Pose(6, new Quaternion(0.10023752f,-0.29614369f,0.38872714f,0.86668481f), new Quaternion(0.44647754f,0.03389583f,-0.16611830f,0.87858613f), new Quaternion(-0.21751568f,-0.53343280f,-0.13244678f,0.80659421f)),
            new Pose(7, new Quaternion(0.04540240f,-0.19605239f,0.48086171f,0.85338977f), new Quaternion(0.46858088f,-0.03538092f,-0.21681469f,0.85567023f), new Quaternion(-0.18695683f,-0.57947983f,-0.15117063f,0.77871543f)),
            new Pose(8, new Quaternion(-0.00404384f,-0.10332241f,0.55813534f,0.82328189f), new Quaternion(0.45298810f,-0.10316486f,-0.25390014f,0.84834752f), new Quaternion(-0.16457789f,-0.60975081f,-0.15425231f,0.75981860f)),
            new Pose(9, new Quaternion(-0.05716024f,-0.01823661f,0.61970214f,0.78254034f), new Quaternion(0.40309340f,-0.16677779f,-0.26312454f,0.86050355f), new Quaternion(-0.16730289f,-0.62738718f,-0.15758282f,0.74401796f)),
            new Pose(10, new Quaternion(-0.08630647f,0.06164508f,0.65159383f,0.75111687f), new Quaternion(0.34633088f,-0.21853645f,-0.25216080f,0.87676204f), new Quaternion(-0.17600159f,-0.63941692f,-0.16379729f,0.73030124f)),
            new Pose(11, new Quaternion(-0.08755872f,0.13345490f,0.66164252f,0.73263391f), new Quaternion(0.29279956f,-0.24971818f,-0.22661027f,0.89473853f), new Quaternion(-0.17931666f,-0.65420759f,-0.17418798f,0.71380426f)),
            new Pose(12, new Quaternion(-0.08145342f,0.19811934f,0.66246791f,0.71780940f), new Quaternion(0.25295567f,-0.26391886f,-0.20099771f,0.90882352f), new Quaternion(-0.16962366f,-0.67538512f,-0.18492749f,0.69345842f)),
            new Pose(13, new Quaternion(-0.08330254f,0.24748396f,0.66729396f,0.69751785f), new Quaternion(0.22920486f,-0.27084365f,-0.18421448f,0.91660999f), new Quaternion(0.15949480f,0.69833807f,0.19633314f,-0.66958095f)),
            new Pose(14, new Quaternion(-0.08392449f,0.27254613f,0.67622986f,0.67925581f), new Quaternion(0.22139220f,-0.27195200f,-0.17807417f,0.91941133f), new Quaternion(0.15461512f,0.71761710f,0.20248466f,-0.64816651f)),
            new Pose(15, new Quaternion(-0.07236070f,0.26568351f,0.68076665f,0.67877314f), new Quaternion(0.22630145f,-0.26732752f,-0.18033335f,0.91913195f), new Quaternion(0.15493236f,0.72671666f,0.20220097f,-0.63796052f)),
            new Pose(16, new Quaternion(-0.04481825f,0.22773688f,0.67840724f,0.69705871f), new Quaternion(0.23946966f,-0.25768106f,-0.18727093f,0.91716103f), new Quaternion(0.15946639f,0.72876166f,0.19620933f,-0.63637945f)),
            new Pose(17, new Quaternion(0.00039090f,0.15970892f,0.67060684f,0.72441657f), new Quaternion(0.25729461f,-0.24666471f,-0.19705182f,0.91330531f), new Quaternion(0.16631087f,0.72375967f,0.18650272f,-0.64321798f)),
            new Pose(18, new Quaternion(0.07013448f,0.07077502f,0.65857580f,0.74588871f), new Quaternion(0.27442207f,-0.23955315f,-0.20765667f,0.90784664f), new Quaternion(0.17705135f,0.70936643f,0.17527071f,-0.65934230f)),
            new Pose(19, new Quaternion(0.14513394f,-0.01624596f,0.64014098f,0.75424912f), new Quaternion(0.28606107f,-0.23803562f,-0.21637501f,0.90260177f), new Quaternion(0.19016039f,0.68586023f,0.16246833f,-0.68340238f)),
            new Pose(20, new Quaternion(0.19925040f,-0.08050642f,0.62273474f,0.75234263f), new Quaternion(0.29413358f,-0.23998494f,-0.22391336f,0.89763883f), new Quaternion(-0.20098891f,-0.66027772f,-0.15001890f,0.70790615f)),
            new Pose(21, new Quaternion(0.21809018f,-0.11415902f,0.61722999f,0.74728276f), new Quaternion(0.30310545f,-0.24249635f,-0.23245551f,0.89178867f), new Quaternion(-0.20580970f,-0.64257458f,-0.14029662f,0.72460827f)),
            new Pose(22, new Quaternion(0.20662082f,-0.12919330f,0.62064509f,0.74526277f), new Quaternion(0.32005652f,-0.23393258f,-0.24105464f,0.88585102f), new Quaternion(-0.20534080f,-0.63744357f,-0.13351926f,0.73052957f)),
            new Pose(23, new Quaternion(0.17929989f,-0.14292881f,0.61917616f,0.75102849f), new Quaternion(0.35532768f,-0.20471205f,-0.25109201f,0.87680558f), new Quaternion(-0.19531797f,-0.64220296f,-0.12455491f,0.73069304f)),
            new Pose(24, new Quaternion(0.15082328f,-0.16229551f,0.60740057f,0.76287421f), new Quaternion(0.40411241f,-0.16109609f,-0.25946873f,0.86221644f), new Quaternion(-0.17784469f,-0.65020702f,-0.11636178f,0.72942583f)),
            new Pose(25, new Quaternion(0.13209886f,-0.18597563f,0.58530337f,0.77806357f), new Quaternion(0.45102510f,-0.11573337f,-0.26055217f,0.84575097f), new Quaternion(-0.16281418f,-0.65468829f,-0.11360338f,0.72936209f)),
            new Pose(26, new Quaternion(0.12555835f,-0.20852628f,0.55181450f,0.79765447f), new Quaternion(0.48313059f,-0.07548114f,-0.25147094f,0.83525433f), new Quaternion(-0.15569635f,-0.65261482f,-0.11391230f,0.73271859f)),
            new Pose(27, new Quaternion(0.12521841f,-0.22535436f,0.49589920f,0.82922840f), new Quaternion(0.48807572f,-0.03601224f,-0.22532839f,0.84244426f), new Quaternion(-0.15455178f,-0.64001884f,-0.10972583f,0.74461391f)),
            new Pose(28, new Quaternion(0.13532798f,-0.23855258f,0.43198184f,0.85916861f), new Quaternion(0.46153868f,0.00043431f,-0.18933508f,0.86667992f), new Quaternion(-0.16034777f,-0.62258523f,-0.09996041f,0.75939722f)),
            new Pose(29, new Quaternion(0.15979263f,-0.25518657f,0.36604680f,0.88054294f), new Quaternion(0.40893799f,0.03440582f,-0.14999658f,0.89949263f), new Quaternion(-0.17012834f,-0.60214987f,-0.08706247f,0.77517225f)),
            new Pose(30, new Quaternion(0.19389596f,-0.28110607f,0.30386739f,0.88940899f), new Quaternion(0.34346224f,0.06714043f,-0.11295045f,0.92992906f), new Quaternion(-0.18022915f,-0.58126753f,-0.07800168f,0.78965895f)),
            new Pose(31, new Quaternion(0.23034911f,-0.31259829f,0.25711557f,0.88493682f), new Quaternion(0.28294884f,0.09769177f,-0.08362559f,0.95047516f), new Quaternion(-0.19039437f,-0.56697381f,-0.08122498f,0.79730370f)),
            new Pose(32, new Quaternion(0.26217122f,-0.34071899f,0.22790560f,0.87363371f), new Quaternion(0.23961006f,0.12505767f,-0.06382854f,0.96066306f), new Quaternion(-0.19761282f,-0.56441318f,-0.09883943f,0.79537268f)),
            new Pose(33, new Quaternion(0.28826024f,-0.36212002f,0.20680004f,0.86197962f), new Quaternion(0.21836614f,0.14509916f,-0.05351282f,0.96353456f), new Quaternion(-0.20063734f,-0.56952871f,-0.11922886f,0.78814096f)),
            new Pose(34, new Quaternion(0.30774585f,-0.37813482f,0.17395692f,0.85559660f), new Quaternion(0.22445883f,0.15220037f,-0.05313396f,0.96105674f), new Quaternion(-0.19735740f,-0.57206212f,-0.11902949f,0.78716387f)),
            new Pose(35, new Quaternion(0.32725101f,-0.39317801f,0.14005600f,0.84776302f), new Quaternion(0.23223975f,0.15993178f,-0.05299931f,0.95795490f), new Quaternion(-0.19014074f,-0.57450651f,-0.11685483f,0.78748570f)),
        };
        // Lead with the foot. The sword draws a slower counter arc on landing.
        static readonly Pose[] kickF =
        {
            new Pose(0, new Quaternion(-0.20425705f,0.90345420f,0.34634708f,-0.14863803f), new Quaternion(0.23807681f,0.25893634f,-0.02949218f,0.93562899f), new Quaternion(-0.15695910f,0.33322433f,0.10946427f,0.92322422f)),
            new Pose(1, new Quaternion(-0.20633679f,0.90373836f,0.32800852f,-0.18191351f), new Quaternion(0.23462080f,0.23778722f,-0.03463375f,0.94191869f), new Quaternion(-0.17041730f,0.33582378f,0.10777663f,0.92008941f)),
            new Pose(2, new Quaternion(-0.20783200f,0.89808148f,0.31512981f,-0.22571822f), new Quaternion(0.23850957f,0.21316347f,-0.04128907f,0.94655678f), new Quaternion(-0.17235691f,0.33643873f,0.10317311f,0.92003119f)),
            new Pose(3, new Quaternion(-0.20510544f,0.88722332f,0.31267270f,-0.27018943f), new Quaternion(0.23991156f,0.19730304f,-0.04515904f,0.94946017f), new Quaternion(-0.17061447f,0.34011936f,0.09749384f,0.91962192f)),
            new Pose(4, new Quaternion(-0.17949659f,0.89355634f,0.28581670f,-0.29605213f), new Quaternion(0.24872716f,0.20118511f,-0.04534471f,0.94636315f), new Quaternion(-0.16720067f,0.34789607f,0.09886767f,0.91718997f)),
            new Pose(5, new Quaternion(-0.17296842f,0.91320575f,0.28518586f,-0.23410726f), new Quaternion(0.23443185f,0.21530648f,-0.03934290f,0.94717314f), new Quaternion(-0.15213298f,0.41758182f,0.13000367f,0.88632953f)),
            new Pose(6, new Quaternion(-0.17946272f,0.93014536f,0.25994847f,-0.18721520f), new Quaternion(0.20793275f,0.22541798f,-0.03293956f,0.95124429f), new Quaternion(-0.15686700f,0.46672671f,0.14205945f,0.85870719f)),
            new Pose(7, new Quaternion(-0.18237941f,0.93980315f,0.23825975f,-0.16352396f), new Quaternion(0.19454166f,0.23213670f,-0.02954508f,0.95257188f), new Quaternion(-0.16565156f,0.49685483f,0.14336407f,0.83972709f)),
            new Pose(8, new Quaternion(-0.19378464f,0.94419906f,0.21704893f,-0.15435479f), new Quaternion(0.18552460f,0.23721679f,-0.02725076f,0.95318740f), new Quaternion(-0.18031746f,0.51599309f,0.13964041f,0.82567385f)),
            new Pose(9, new Quaternion(-0.20946934f,0.94152498f,0.20736497f,-0.16325767f), new Quaternion(0.18016276f,0.23901010f,-0.02617145f,0.95379799f), new Quaternion(-0.19578765f,0.52547710f,0.13315716f,0.81719654f)),
            new Pose(10, new Quaternion(-0.22128108f,0.93323290f,0.20192914f,-0.19833219f), new Quaternion(0.17938138f,0.23385820f,-0.02705419f,0.95519670f), new Quaternion(-0.20577716f,0.52171266f,0.12047045f,0.81912058f)),
            new Pose(11, new Quaternion(-0.24527873f,0.91741048f,0.19198441f,-0.24766579f), new Quaternion(0.17911183f,0.22585204f,-0.02854968f,0.95712837f), new Quaternion(-0.21660236f,0.50861938f,0.11149201f,0.82580826f)),
            new Pose(12, new Quaternion(-0.28291170f,0.89963870f,0.18542938f,-0.27609261f), new Quaternion(0.17917685f,0.22895850f,-0.02796394f,0.95639515f), new Quaternion(-0.22726790f,0.50312970f,0.10843163f,0.82671179f)),
            new Pose(13, new Quaternion(-0.31772249f,0.88820467f,0.18321085f,-0.27672852f), new Quaternion(0.17951373f,0.23953002f,-0.02598420f,0.95379506f), new Quaternion(-0.23169500f,0.51093037f,0.10583530f,0.82101551f)),
            new Pose(14, new Quaternion(-0.34525208f,0.88068409f,0.17747283f,-0.27147730f), new Quaternion(0.17970648f,0.24435306f,-0.02508284f,0.95255867f), new Quaternion(-0.23230022f,0.52023252f,0.10442036f,0.81516325f)),
            new Pose(15, new Quaternion(-0.36237318f,0.87470933f,0.17161472f,-0.27224558f), new Quaternion(0.17977874f,0.24881824f,-0.02423549f,0.95141039f), new Quaternion(-0.23307732f,0.51761432f,0.10265986f,0.81683005f)),
            new Pose(16, new Quaternion(-0.36550235f,0.87299471f,0.17101138f,-0.27394047f), new Quaternion(0.17994585f,0.25346792f,-0.02336095f,0.95017250f), new Quaternion(-0.23318651f,0.50924877f,0.09980576f,0.82239197f)),
            new Pose(17, new Quaternion(-0.35348069f,0.87345284f,0.17419727f,-0.28598399f), new Quaternion(0.18006966f,0.25616001f,-0.02285863f,0.94943902f), new Quaternion(-0.22830097f,0.48966752f,0.09324697f,0.83630699f)),
            new Pose(18, new Quaternion(-0.34426029f,0.87596222f,0.18005216f,-0.28593050f), new Quaternion(0.18001779f,0.25541618f,-0.02299529f,0.94964593f), new Quaternion(-0.22639608f,0.47739016f,0.08948656f,0.84429592f)),
            new Pose(19, new Quaternion(-0.34035055f,0.88044958f,0.19115356f,-0.26912890f), new Quaternion(0.18036783f,0.25352394f,-0.02340223f,0.95007652f), new Quaternion(-0.22584888f,0.47866310f,0.08931761f,0.84373946f)),
            new Pose(20, new Quaternion(-0.33995173f,0.88520965f,0.20579770f,-0.24183465f), new Quaternion(0.18152848f,0.25211525f,-0.02381485f,0.95022006f), new Quaternion(-0.22526826f,0.48915759f,0.09231277f,0.83753055f)),
            new Pose(21, new Quaternion(-0.34199919f,0.88860371f,0.22291319f,-0.20911649f), new Quaternion(0.18275776f,0.25280146f,-0.02382924f,0.94980166f), new Quaternion(-0.22383335f,0.50454142f,0.09758886f,0.82813827f)),
            new Pose(22, new Quaternion(-0.34658640f,0.88900814f,0.24114434f,-0.17717728f), new Quaternion(0.18244646f,0.25364914f,-0.02362714f,0.94964054f), new Quaternion(-0.22158773f,0.52098021f,0.10670640f,0.81736910f)),
            new Pose(23, new Quaternion(-0.34935530f,0.88730982f,0.25273218f,-0.16358058f), new Quaternion(0.17968567f,0.24711614f,-0.02455040f,0.95186341f), new Quaternion(-0.21177808f,0.53208671f,0.11811268f,0.81122326f)),
            new Pose(24, new Quaternion(-0.34981933f,0.88525613f,0.25200797f,-0.17447064f), new Quaternion(0.17996688f,0.23147491f,-0.02759552f,0.95565149f), new Quaternion(-0.19488509f,0.53313228f,0.13347270f,0.81238833f)),
            new Pose(25, new Quaternion(-0.33275846f,0.88633882f,0.25269553f,-0.19955018f), new Quaternion(0.19832129f,0.21553729f,-0.03362304f,0.95555316f), new Quaternion(-0.16300885f,0.52992528f,0.14441446f,0.81960464f)),
            new Pose(26, new Quaternion(-0.29812316f,0.88916339f,0.26065668f,-0.22927961f), new Quaternion(0.23597579f,0.20304433f,-0.04271836f,0.94934902f), new Quaternion(-0.12105382f,0.52397149f,0.15071484f,0.82950882f)),
            new Pose(27, new Quaternion(-0.25696449f,0.89044252f,0.27267724f,-0.25831860f), new Quaternion(0.28032228f,0.19318485f,-0.05299345f,0.93877086f), new Quaternion(-0.08184307f,0.51443621f,0.15255580f,0.83987132f)),
            new Pose(28, new Quaternion(-0.21684923f,0.88678133f,0.28931901f,-0.28790587f), new Quaternion(0.32229276f,0.18501108f,-0.06286863f,0.92625364f), new Quaternion(-0.05176535f,0.50034144f,0.15311785f,0.85060785f)),
            new Pose(29, new Quaternion(-0.18216675f,0.87928830f,0.30525473f,-0.31699670f), new Quaternion(0.35616183f,0.17851841f,-0.07108431f,0.91445446f), new Quaternion(-0.03163138f,0.48290268f,0.15429122f,0.86139345f)),
            new Pose(30, new Quaternion(-0.15506707f,0.86980742f,0.31560001f,-0.34610097f), new Quaternion(0.37859800f,0.17464216f,-0.07647244f,0.90571278f), new Quaternion(-0.02252639f,0.46121290f,0.15472353f,0.87340475f)),
            new Pose(31, new Quaternion(-0.13467564f,0.85965747f,0.31779871f,-0.37663707f), new Quaternion(0.39317292f,0.17430732f,-0.07902252f,0.89932611f), new Quaternion(-0.02428296f,0.43236792f,0.15452667f,0.88802580f)),
            new Pose(32, new Quaternion(-0.11867504f,0.84954059f,0.31173655f,-0.40867755f), new Quaternion(0.40113966f,0.17570080f,-0.07966323f,0.89547193f), new Quaternion(-0.03310182f,0.39631836f,0.15413853f,0.90447628f)),
            new Pose(33, new Quaternion(-0.10551807f,0.83807573f,0.29925753f,-0.44377914f), new Quaternion(0.40405221f,0.17762185f,-0.07922692f,0.89382066f), new Quaternion(-0.04675086f,0.35234106f,0.15402800f,0.92192489f)),
            new Pose(34, new Quaternion(-0.09559551f,0.82155800f,0.28535654f,-0.48422681f), new Quaternion(0.40545448f,0.18064214f,-0.07803130f,0.89268482f), new Quaternion(-0.06585953f,0.29940404f,0.15577742f,0.93901711f)),
            new Pose(35, new Quaternion(-0.09258351f,0.79908289f,0.27079923f,-0.52873680f), new Quaternion(0.40594809f,0.18404333f,-0.07651418f,0.89189673f), new Quaternion(-0.09198183f,0.23931881f,0.16153753f,0.95298031f)),
            new Pose(36, new Quaternion(-0.09771755f,0.77373536f,0.24234750f,-0.57710706f), new Quaternion(0.38768024f,0.18314353f,-0.07420532f,0.90036440f), new Quaternion(-0.11833201f,0.17140310f,0.16141212f,0.96465778f)),
            new Pose(37, new Quaternion(-0.10872015f,0.74400686f,0.19231302f,-0.63059450f), new Quaternion(0.33719386f,0.17254324f,-0.07009386f,0.92283042f), new Quaternion(-0.13305359f,0.09464455f,0.14203139f,0.97630233f)),
            new Pose(38, new Quaternion(-0.13095899f,0.70685844f,0.14989633f,-0.67877240f), new Quaternion(0.29737726f,0.15886088f,-0.06718848f,0.93905042f), new Quaternion(-0.15428447f,0.02284414f,0.12576182f,0.97972364f)),
            new Pose(39, new Quaternion(0.15990489f,-0.66872927f,-0.11191065f,0.71743125f), new Quaternion(0.26229320f,0.14290099f,-0.06441579f,0.95217235f), new Quaternion(-0.17818393f,-0.04128567f,0.10765763f,0.97721841f)),
            new Pose(40, new Quaternion(0.18921798f,-0.63275776f,-0.07587137f,0.74703260f), new Quaternion(0.22695982f,0.12451045f,-0.06070267f,0.96400289f), new Quaternion(-0.19941379f,-0.09738648f,0.08316145f,0.97151129f)),
            new Pose(41, new Quaternion(0.21377691f,-0.59912120f,-0.04524479f,0.77026368f), new Quaternion(0.19828335f,0.10579679f,-0.05732894f,0.97273025f), new Quaternion(-0.21665397f,-0.14654364f,0.05511309f,0.96361225f)),
            new Pose(42, new Quaternion(0.22966141f,-0.57015355f,-0.01832831f,0.78857127f), new Quaternion(0.18023339f,0.08867569f,-0.05562869f,0.97803783f), new Quaternion(-0.22980329f,-0.18830882f,0.02662577f,0.95447436f)),
            new Pose(43, new Quaternion(0.23445423f,-0.54891060f,0.00449200f,0.80231427f), new Quaternion(0.17325361f,0.07661245f,-0.05584220f,0.98030371f), new Quaternion(-0.23773002f,-0.22000972f,0.00223393f,0.94608413f)),
            new Pose(44, new Quaternion(0.23698998f,-0.53530136f,0.01867562f,0.81051800f), new Quaternion(0.17246590f,0.07187923f,-0.05650974f,0.98076273f), new Quaternion(-0.24065588f,-0.24517298f,-0.01517365f,0.93901263f)),
            new Pose(45, new Quaternion(0.24203096f,-0.53118701f,0.02521666f,0.81155745f), new Quaternion(0.17265219f,0.07537341f,-0.05589027f,0.98050311f), new Quaternion(-0.24062984f,-0.26472846f,-0.02327724f,0.93352788f)),
            new Pose(46, new Quaternion(0.24701883f,-0.53499565f,0.02498934f,0.80754993f), new Quaternion(0.17312494f,0.08376534f,-0.05440995f,0.97982176f), new Quaternion(-0.23556436f,-0.27870732f,-0.02444206f,0.93071706f)),
            new Pose(47, new Quaternion(0.24939682f,-0.54342969f,0.01858887f,0.80133629f), new Quaternion(0.17949161f,0.09455237f,-0.05422351f,0.97770262f), new Quaternion(-0.22779079f,-0.28954212f,-0.02146714f,0.92941696f)),
            new Pose(48, new Quaternion(0.24862303f,-0.55398241f,0.00662828f,0.79451000f), new Quaternion(0.19355497f,0.10627050f,-0.05588389f,0.97371456f), new Quaternion(-0.21914773f,-0.29839842f,-0.01519769f,0.92881736f)),
            new Pose(49, new Quaternion(0.24545848f,-0.56584974f,-0.00828251f,0.78708043f), new Quaternion(0.21133940f,0.11756901f,-0.05826231f,0.96856527f), new Quaternion(-0.21073775f,-0.30461609f,-0.00665311f,0.92884572f)),
            new Pose(50, new Quaternion(0.24332881f,-0.57889059f,-0.02124796f,0.77796227f), new Quaternion(0.22461605f,0.12701253f,-0.05947215f,0.96430209f), new Quaternion(-0.20377915f,-0.30788155f,0.00007226f,0.92934547f)),
            new Pose(51, new Quaternion(0.24698901f,-0.59360001f,-0.02686500f,0.76545002f), new Quaternion(0.22602600f,0.13279623f,-0.05838691f,0.96325925f), new Quaternion(-0.20070391f,-0.30801239f,-0.00049978f,0.92997100f)),
            new Pose(52, new Quaternion(0.24984402f,-0.61209004f,-0.03623300f,0.74940705f), new Quaternion(0.22644824f,0.13985725f,-0.05672841f,0.96225934f), new Quaternion(-0.20029764f,-0.30445047f,-0.00098438f,0.93123026f)),
        };
        // Keep a compact lift with the point rising after the foot.
        static readonly Pose[] kickU =
        {
            new Pose(0, new Quaternion(-0.27037998f,0.84853292f,0.28274497f,-0.35628897f), new Quaternion(0.23563783f,0.15368929f,-0.05535212f,0.95801386f), new Quaternion(-0.18391404f,0.13976927f,0.09036191f,0.96874914f)),
            new Pose(1, new Quaternion(-0.29907476f,0.80999975f,0.16556072f,-0.47649171f), new Quaternion(0.17382321f,0.10252569f,-0.05099241f,0.97809700f), new Quaternion(-0.23860931f,-0.00221012f,0.04118435f,0.97023944f)),
            new Pose(2, new Quaternion(-0.36279192f,0.72029230f,0.08332595f,-0.58533564f), new Quaternion(0.17439920f,0.09809703f,-0.05201711f,0.97839466f), new Quaternion(-0.25389334f,-0.14722639f,-0.02271906f,0.95569159f)),
            new Pose(3, new Quaternion(0.36604372f,-0.62674798f,0.02226483f,0.68753418f), new Quaternion(0.18560902f,0.12412412f,-0.04996605f,0.97347105f), new Quaternion(-0.24536329f,-0.29607508f,-0.06882876f,0.92054278f)),
            new Pose(4, new Quaternion(0.33701340f,-0.52113292f,0.12813564f,0.77357851f), new Quaternion(0.20668845f,0.13947153f,-0.05201733f,0.96701695f), new Quaternion(-0.22836692f,-0.43467013f,-0.09957834f,0.86544473f)),
            new Pose(5, new Quaternion(0.29475269f,-0.42284391f,0.21035723f,0.83070676f), new Quaternion(0.22299444f,0.09506265f,-0.06700167f,0.96785709f), new Quaternion(-0.21780362f,-0.48568066f,-0.08843357f,0.84193550f)),
            new Pose(6, new Quaternion(0.26113931f,-0.35630870f,0.25702618f,0.85952773f), new Quaternion(0.23413701f,0.06050963f,-0.07949244f,0.96705708f), new Quaternion(-0.20538882f,-0.52235348f,-0.08179501f,0.82357262f)),
            new Pose(7, new Quaternion(0.23534920f,-0.30024002f,0.29631454f,0.87559373f), new Quaternion(0.23216098f,0.00014827f,-0.09533266f,0.96799429f), new Quaternion(-0.19320085f,-0.53949692f,-0.09709259f,0.81375029f)),
            new Pose(8, new Quaternion(0.21427668f,-0.26364973f,0.32252777f,0.88348750f), new Quaternion(0.22363170f,-0.06967308f,-0.11130236f,0.96578792f), new Quaternion(-0.17899220f,-0.53837980f,-0.12869822f,0.81335463f)),
            new Pose(9, new Quaternion(0.18840695f,-0.24383084f,0.33238676f,0.89138566f), new Quaternion(0.21591041f,-0.12833780f,-0.12439834f,0.95991518f), new Quaternion(-0.16118182f,-0.52782500f,-0.15474452f,0.81943598f)),
            new Pose(10, new Quaternion(0.18160824f,-0.23658801f,0.33761857f,0.89278119f), new Quaternion(0.22174370f,-0.16471807f,-0.13942780f,0.95092459f), new Quaternion(-0.15921136f,-0.51609364f,-0.16678782f,0.82491267f)),
            new Pose(11, new Quaternion(0.20840003f,-0.23833379f,0.34204926f,0.88474219f), new Quaternion(0.24556694f,-0.18219514f,-0.16144224f,0.93831669f), new Quaternion(-0.16965176f,-0.50471909f,-0.17790520f,0.82754255f)),
            new Pose(12, new Quaternion(0.24525128f,-0.24263862f,0.34420265f,0.87321409f), new Quaternion(0.27351678f,-0.18077766f,-0.18010258f,0.92740017f), new Quaternion(-0.18207316f,-0.49763302f,-0.17525940f,0.82975592f)),
            new Pose(13, new Quaternion(0.27367401f,-0.24945695f,0.36032190f,0.85617866f), new Quaternion(0.29138980f,-0.17379030f,-0.18933469f,0.92143436f), new Quaternion(-0.19211034f,-0.49961128f,-0.16768983f,0.82786611f)),
            new Pose(14, new Quaternion(0.29138724f,-0.24911128f,0.38114910f,0.84128616f), new Quaternion(0.27227796f,-0.16993985f,-0.17466306f,0.93084799f), new Quaternion(-0.19715367f,-0.51122635f,-0.14847388f,0.82324575f)),
            new Pose(15, new Quaternion(0.30278267f,-0.25359197f,0.42991680f,0.81190228f), new Quaternion(0.22317736f,-0.17868725f,-0.14502325f,0.94722278f), new Quaternion(-0.20938193f,-0.53028272f,-0.13453950f,0.81046812f)),
            new Pose(16, new Quaternion(0.31611596f,-0.26397375f,0.47939971f,0.77496095f), new Quaternion(0.17443387f,-0.18339601f,-0.11388948f,0.96071219f), new Quaternion(-0.22440625f,-0.55006645f,-0.12053976f,0.79532314f)),
            new Pose(17, new Quaternion(0.33281850f,-0.28845660f,0.50097686f,0.74501465f), new Quaternion(0.15376042f,-0.17249997f,-0.09772022f,0.96801459f), new Quaternion(-0.22417545f,-0.55965989f,-0.11570403f,0.78939138f)),
            new Pose(18, new Quaternion(0.34659462f,-0.32604216f,0.51337367f,0.71415416f), new Quaternion(0.15531016f,-0.14560755f,-0.09275849f,0.97266287f), new Quaternion(-0.21329772f,-0.56227702f,-0.13388299f,0.78766997f)),
            new Pose(19, new Quaternion(0.35302300f,-0.35223121f,0.52659919f,0.68847747f), new Quaternion(0.15886393f,-0.10787544f,-0.08672534f,0.97754993f), new Quaternion(-0.18975262f,-0.57307304f,-0.16797573f,0.77933650f)),
            new Pose(20, new Quaternion(0.34736678f,-0.36717229f,0.53969323f,0.67323997f), new Quaternion(0.16243332f,-0.06824136f,-0.08032318f,0.98107427f), new Quaternion(-0.15846081f,-0.58686218f,-0.19953392f,0.76855004f)),
            new Pose(21, new Quaternion(0.33703572f,-0.37366836f,0.54910920f,0.66727653f), new Quaternion(0.16465103f,-0.03499570f,-0.07459435f,0.98290438f), new Quaternion(-0.12606563f,-0.59543484f,-0.22145719f,0.76191963f)),
            new Pose(22, new Quaternion(0.32032528f,-0.37283196f,0.55900354f,0.66775976f), new Quaternion(0.16670352f,-0.01296342f,-0.07106635f,0.98335724f), new Quaternion(-0.10814161f,-0.59926126f,-0.23066592f,0.75893647f)),
            new Pose(23, new Quaternion(0.30335103f,-0.35878457f,0.57089256f,0.67330043f), new Quaternion(0.16728626f,-0.00278869f,-0.06927749f,0.98346742f), new Quaternion(-0.10268716f,-0.59954941f,-0.23305135f,0.75873772f)),
            new Pose(24, new Quaternion(0.29282693f,-0.34900056f,0.57508080f,0.67950943f), new Quaternion(0.16761928f,0.00732778f,-0.06740517f,0.98351747f), new Quaternion(-0.10016573f,-0.58654046f,-0.23395944f,0.76889537f)),
            new Pose(25, new Quaternion(0.29458549f,-0.36420696f,0.55578922f,0.68678309f), new Quaternion(0.16920129f,0.02230098f,-0.06506528f,0.98317857f), new Quaternion(-0.09153936f,-0.54879681f,-0.23800048f,0.79611455f)),
            new Pose(26, new Quaternion(0.29777739f,-0.38703979f,0.52706191f,0.69551029f), new Quaternion(0.17790915f,0.02770494f,-0.06728373f,0.98135298f), new Quaternion(-0.09776330f,-0.50123374f,-0.23545746f,0.82690196f)),
            new Pose(27, new Quaternion(0.29906612f,-0.41913684f,0.49391026f,0.70066855f), new Quaternion(0.17639124f,0.02221074f,-0.06784185f,0.98172822f), new Quaternion(-0.11785352f,-0.44757789f,-0.22600310f,0.85715062f)),
            new Pose(28, new Quaternion(0.29988191f,-0.46851931f,0.44975216f,0.69877284f), new Quaternion(0.16858949f,0.01531790f,-0.06620712f,0.98334102f), new Quaternion(-0.14245144f,-0.38493886f,-0.20414729f,0.88873705f)),
            new Pose(29, new Quaternion(0.31329265f,-0.53288124f,0.40296089f,0.67491319f), new Quaternion(0.16879890f,0.01700793f,-0.06595667f,0.98329415f), new Quaternion(-0.17989675f,-0.31313224f,-0.17273444f,0.91637774f)),
            new Pose(30, new Quaternion(0.34160060f,-0.60220741f,0.34311321f,0.63476657f), new Quaternion(0.16988896f,0.02955183f,-0.06389622f,0.98294542f), new Quaternion(-0.21923368f,-0.23316742f,-0.13012137f,0.93842313f)),
            new Pose(31, new Quaternion(-0.35091599f,0.68049049f,-0.26129795f,-0.58780443f), new Quaternion(0.17138994f,0.05499853f,-0.05944132f,0.98186933f), new Quaternion(-0.23674819f,-0.14410104f,-0.09248488f,0.95636381f)),
            new Pose(32, new Quaternion(-0.35760458f,0.73270815f,-0.18717153f,-0.54792750f), new Quaternion(0.17290690f,0.08850918f,-0.05342436f,0.97949741f), new Quaternion(-0.24262480f,-0.06373643f,-0.05697894f,0.96634584f)),
            new Pose(33, new Quaternion(-0.36297874f,0.75680066f,-0.15355011f,-0.52146098f), new Quaternion(0.17490462f,0.12196619f,-0.04755135f,0.97584399f), new Quaternion(-0.25161916f,-0.00930915f,-0.03493466f,0.96715082f)),
            new Pose(34, new Quaternion(-0.36197218f,0.75706215f,-0.14034816f,-0.52548591f), new Quaternion(0.17619054f,0.14345379f,-0.04377838f,0.97286246f), new Quaternion(-0.24995998f,0.00287663f,-0.01826634f,0.96807958f)),
            new Pose(35, new Quaternion(-0.35458826f,0.73626390f,-0.14867011f,-0.55684813f), new Quaternion(0.17690226f,0.14789285f,-0.04306843f,0.97210000f), new Quaternion(-0.24455511f,-0.02761122f,-0.00716564f,0.96921570f)),
            new Pose(36, new Quaternion(-0.34996401f,0.69183295f,-0.17442834f,-0.60701493f), new Quaternion(0.18398408f,0.13905912f,-0.04652440f,0.97192999f), new Quaternion(-0.24310194f,-0.09549645f,-0.00380311f,0.96528100f)),
            new Pose(37, new Quaternion(0.32557221f,-0.63447243f,0.20764236f,0.66957607f), new Quaternion(0.21386075f,0.12007524f,-0.05834572f,0.96769897f), new Quaternion(-0.24475342f,-0.18867907f,-0.00597478f,0.95103116f)),
            new Pose(38, new Quaternion(0.28271265f,-0.56670501f,0.24956449f,0.73255481f), new Quaternion(0.26280339f,0.09070647f,-0.07994677f,0.95724356f), new Quaternion(-0.24740478f,-0.29187167f,-0.00989631f,0.92385273f)),
            new Pose(39, new Quaternion(0.22469533f,-0.48881413f,0.29921958f,0.78806116f), new Quaternion(0.32494408f,0.04740388f,-0.11467908f,0.93755689f), new Quaternion(-0.24314171f,-0.39441678f,-0.02152392f,0.88592000f)),
            new Pose(40, new Quaternion(0.19706573f,-0.45313982f,0.32139945f,0.80779440f), new Quaternion(0.36414741f,0.02686621f,-0.13732449f,0.92076971f), new Quaternion(-0.24004229f,-0.45388371f,-0.03039279f,0.85758123f)),
            new Pose(41, new Quaternion(0.18307390f,-0.42962478f,0.32859983f,0.82093157f), new Quaternion(0.38357577f,0.01854446f,-0.14873033f,0.91126561f), new Quaternion(-0.23733486f,-0.49863081f,-0.03399169f,0.83299702f)),
            new Pose(42, new Quaternion(0.16750704f,-0.40428910f,0.33480508f,0.83450421f), new Quaternion(0.40172511f,0.01153051f,-0.15906078f,0.90176696f), new Quaternion(-0.23624478f,-0.54104774f,-0.03770940f,0.80624670f)),
        };
        // Let the advancing arm pass the free sleeve. On the way back,
        // the bent knee rises past the pommel. Carry the original step
        // timing through frame 19 and finish the weight transfer only
        // if the fighter is still at rest after the step.
        static readonly Pose[] frontStep =
        {
            new Pose(0, new Quaternion(-0.14195901f,0.86578108f,0.47901804f,0.02850400f), new Quaternion(0.42375619f,0.23442400f,-0.05444808f,0.87321904f), new Quaternion(-0.11225755f,0.49566487f,0.17964885f,0.84228313f)),
            new Pose(1, new Quaternion(-0.08684147f,0.82692700f,0.55541380f,0.01287661f), new Quaternion(0.45441366f,0.21538852f,-0.06630138f,0.86181213f), new Quaternion(-0.05422896f,0.49315921f,0.20416890f,0.84390063f)),
            new Pose(2, new Quaternion(-0.03693650f,0.80734145f,0.58891221f,0.00422957f), new Quaternion(0.45646551f,0.20429680f,-0.07241190f,0.86293602f), new Quaternion(-0.03159210f,0.47817794f,0.20540168f,0.85332171f)),
            new Pose(3, new Quaternion(0.00308080f,0.87919408f,0.47444554f,0.04370018f), new Quaternion(0.41821170f,0.19434015f,-0.07327924f,0.88428561f), new Quaternion(-0.08204536f,0.49472642f,0.19958459f,0.84183153f)),
            new Pose(4, new Quaternion(-0.02426569f,0.88937961f,0.45130624f,0.06883135f), new Quaternion(0.37807843f,0.20214637f,-0.06455640f,0.90112486f), new Quaternion(-0.13419931f,0.52038479f,0.19909672f,0.81948198f)),
            new Pose(5, new Quaternion(-0.07466175f,0.88271835f,0.45721585f,0.07866126f), new Quaternion(0.35951998f,0.21474576f,-0.05696276f,0.90630287f), new Quaternion(-0.16095228f,0.53901115f,0.19649086f,0.80308946f)),
            new Pose(6, new Quaternion(-0.12016583f,0.87597442f,0.46142339f,0.07292088f), new Quaternion(0.35439400f,0.22524138f,-0.05216186f,0.90606311f), new Quaternion(-0.16920388f,0.55052035f,0.19044064f,0.79500299f)),
            new Pose(7, new Quaternion(-0.15070192f,0.86636276f,0.47307914f,0.05385751f), new Quaternion(0.36243184f,0.23102743f,-0.05067545f,0.90149958f), new Quaternion(-0.16573692f,0.55350206f,0.18864871f,0.79408967f)),
            new Pose(8, new Quaternion(-0.16541530f,0.86259170f,0.47714702f,0.03006750f), new Quaternion(0.38356084f,0.22983188f,-0.05321315f,0.89287555f), new Quaternion(-0.15674353f,0.54712822f,0.19539598f,0.79868804f)),
            new Pose(9, new Quaternion(-0.17138693f,0.86236798f,0.47634441f,-0.00663274f), new Quaternion(0.40394596f,0.21955566f,-0.05976524f,0.88603109f), new Quaternion(-0.14819881f,0.53225577f,0.20718884f,0.80734980f)),
            new Pose(10, new Quaternion(-0.15105909f,0.86318946f,0.48164715f,0.01005629f), new Quaternion(0.42112723f,0.22625292f,-0.05812114f,0.87640368f), new Quaternion(-0.12235293f,0.53091078f,0.19647034f,0.81520728f)),
            new Pose(11, new Quaternion(-0.14928994f,0.86371441f,0.48124341f,0.01071052f), new Quaternion(0.43278192f,0.22600675f,-0.05914793f,0.87070218f), new Quaternion(-0.10810658f,0.52552919f,0.19377039f,0.82133128f)),
            new Pose(12, new Quaternion(-0.14869610f,0.86485469f,0.47922635f,0.01606050f), new Quaternion(0.43791035f,0.22623464f,-0.05940837f,0.86805706f), new Quaternion(-0.10167987f,0.52271829f,0.19224565f,0.82429873f)),
            new Pose(13, new Quaternion(-0.14482124f,0.86505830f,0.47992707f,0.01926041f), new Quaternion(0.43627187f,0.22760756f,-0.05859415f,0.86857836f), new Quaternion(-0.09969857f,0.52223162f,0.19051603f,0.82525025f)),
            new Pose(14, new Quaternion(-0.14348545f,0.86530569f,0.47977107f,0.02185661f), new Quaternion(0.43484262f,0.22878829f,-0.05789622f,0.86903155f), new Quaternion(-0.09924051f,0.52216162f,0.18964990f,0.82554920f)),
            new Pose(15, new Quaternion(-0.14376970f,0.86562351f,0.47905874f,0.02299841f), new Quaternion(0.43468395f,0.22974114f,-0.05740413f,0.86889219f), new Quaternion(-0.09855864f,0.52197183f,0.18914755f,0.82586610f)),
            new Pose(16, new Quaternion(-0.14299596f,0.86552077f,0.47956601f,0.02103316f), new Quaternion(0.43513607f,0.23068221f,-0.05695942f,0.86844570f), new Quaternion(-0.09575293f,0.52133047f,0.18791135f,0.82688285f)),
            new Pose(17, new Quaternion(-0.14389175f,0.86495088f,0.48045767f,0.01776439f), new Quaternion(0.43599973f,0.23200351f,-0.05634760f,0.86770015f), new Quaternion(-0.09262397f,0.52089827f,0.18684316f,0.82775324f)),
            new Pose(18, new Quaternion(-0.14661461f,0.86413806f,0.48120154f,0.01465037f), new Quaternion(0.43670299f,0.23344100f,-0.05566314f,0.86700485f), new Quaternion(-0.09000161f,0.52074270f,0.18612918f,0.82830108f)),
            new Pose(19, new Quaternion(-0.14899800f,0.86364508f,0.48139237f,0.01334754f), new Quaternion(0.43606477f,0.23449905f,-0.05508712f,0.86707735f), new Quaternion(-0.08918010f,0.52095451f,0.18582181f,0.82832576f)),
            new Pose(20, new Quaternion(-0.15887105f,0.87229267f,0.46233075f,-0.01075914f), new Quaternion(0.40541862f,0.24055749f,-0.05069432f,0.88045325f), new Quaternion(-0.10189575f,0.49163496f,0.17449886f,0.84703157f)),
            new Pose(21, new Quaternion(-0.16859221f,0.88057680f,0.44166289f,-0.03309161f), new Quaternion(0.37253558f,0.24582979f,-0.04633562f,0.89366547f), new Quaternion(-0.11601896f,0.46153336f,0.16316916f,0.86423515f)),
            new Pose(22, new Quaternion(-0.17826769f,0.88775282f,0.42070622f,-0.05587350f), new Quaternion(0.33828290f,0.25060366f,-0.04187276f,0.90609556f), new Quaternion(-0.12918833f,0.43033071f,0.15120971f,0.88048934f)),
            new Pose(23, new Quaternion(-0.18821202f,0.89351781f,0.39976914f,-0.07991736f), new Quaternion(0.30344707f,0.25517919f,-0.03723479f,0.91728786f), new Quaternion(-0.14071992f,0.39823179f,0.13841554f,0.89579601f)),
            new Pose(24, new Quaternion(-0.19863451f,0.89772292f,0.37886179f,-0.10536425f), new Quaternion(0.26904326f,0.25963304f,-0.03251853f,0.92690288f), new Quaternion(-0.14995155f,0.36538047f,0.12461831f,0.91020982f)),
            new Pose(25, new Quaternion(-0.21117595f,0.89979377f,0.35825791f,-0.13201197f), new Quaternion(0.23629040f,0.26413964f,-0.02783770f,0.93467757f), new Quaternion(-0.15624032f,0.33209443f,0.10958540f,0.92373876f)),
            new Pose(26, new Quaternion(-0.21117595f,0.89979377f,0.35825791f,-0.13201197f), new Quaternion(0.23594213f,0.26416229f,-0.02779815f,0.93476032f), new Quaternion(-0.15624073f,0.33209575f,0.10958542f,0.92373821f)),
        };
        static readonly Pose[] rearStep =
        {
            new Pose(0, new Quaternion(-0.14916794f,0.85996764f,0.48735979f,0.02617299f), new Quaternion(0.41132152f,0.23712079f,-0.05249765f,0.87853989f), new Quaternion(-0.10572870f,0.49646367f,0.17482355f,0.84367174f)),
            new Pose(1, new Quaternion(-0.07702276f,0.90055365f,0.41006330f,-0.12214215f), new Quaternion(0.42348194f,0.08984227f,-0.12612878f,0.89257097f), new Quaternion(-0.04025264f,0.50911892f,0.07392123f,0.85657067f)),
            new Pose(2, new Quaternion(-0.11719234f,0.88281770f,0.35141190f,-0.28880537f), new Quaternion(0.41534381f,0.00122881f,-0.16995993f,0.89364514f), new Quaternion(-0.06780393f,0.50013946f,0.03198698f,0.86269345f)),
            new Pose(3, new Quaternion(-0.20244954f,0.79935866f,0.36525067f,-0.43200910f), new Quaternion(0.36232339f,-0.01886111f,-0.15761597f,0.91843520f), new Quaternion(-0.10522501f,0.52149246f,-0.03073560f,0.84618475f)),
            new Pose(4, new Quaternion(-0.33612351f,0.76567280f,0.38166721f,-0.39382267f), new Quaternion(0.25597073f,0.02601057f,-0.09715117f,0.96143855f), new Quaternion(-0.16975836f,0.58943461f,-0.13892623f,0.77746283f)),
            new Pose(5, new Quaternion(-0.39828904f,0.74255322f,0.38246652f,-0.37907772f), new Quaternion(0.24234765f,0.09462426f,-0.07280204f,0.96281552f), new Quaternion(-0.14796527f,0.57702458f,-0.07981642f,0.79923604f)),
            new Pose(6, new Quaternion(-0.37120756f,0.76964144f,0.38384840f,-0.35002485f), new Quaternion(0.24892127f,0.12977071f,-0.06491230f,0.95759290f), new Quaternion(-0.10627763f,0.56295483f,-0.01080490f,0.81955487f)),
            new Pose(7, new Quaternion(-0.33043506f,0.79254559f,0.38733414f,-0.33564331f), new Quaternion(0.26346979f,0.15081431f,-0.06237906f,0.95076157f), new Quaternion(-0.06770440f,0.53755590f,0.05747799f,0.83853805f)),
            new Pose(8, new Quaternion(-0.31129870f,0.80274288f,0.38326643f,-0.33437080f), new Quaternion(0.26220211f,0.16775615f,-0.05719021f,0.94859749f), new Quaternion(-0.04748405f,0.52348256f,0.08860398f,0.84608546f)),
            new Pose(9, new Quaternion(-0.30749320f,0.81243817f,0.35701465f,-0.34341330f), new Quaternion(0.25336456f,0.17681862f,-0.05286402f,0.94960359f), new Quaternion(-0.04433068f,0.52875422f,0.07696186f,0.84411530f)),
            new Pose(10, new Quaternion(-0.31981508f,0.82030033f,0.30772052f,-0.36074056f), new Quaternion(0.22860277f,0.18013876f,-0.04716340f,0.95554509f), new Quaternion(-0.05304916f,0.54820079f,0.02608431f,0.83425493f)),
            new Pose(11, new Quaternion(-0.33855933f,0.82647979f,0.25162177f,-0.37282062f), new Quaternion(0.20354800f,0.18522092f,-0.04111063f,0.96050577f), new Quaternion(-0.07156229f,0.57585166f,-0.04093963f,0.81338653f)),
            new Pose(12, new Quaternion(-0.35575353f,0.83090900f,0.21767818f,-0.36830133f), new Quaternion(0.19744557f,0.19737002f,-0.03734307f,0.95951332f), new Quaternion(-0.10230311f,0.60158855f,-0.08769511f,0.78735942f)),
            new Pose(13, new Quaternion(-0.40153131f,0.80286050f,0.24875570f,-0.36374196f), new Quaternion(0.17738921f,0.21878721f,-0.02962906f,0.95905544f), new Quaternion(-0.19780404f,0.61477889f,-0.08565656f,0.75867215f)),
            new Pose(14, new Quaternion(-0.39501662f,0.80321300f,0.25086774f,-0.36861379f), new Quaternion(0.17722461f,0.22200751f,-0.02899265f,0.95836503f), new Quaternion(-0.20883290f,0.61689114f,-0.08567439f,0.75398544f)),
            new Pose(15, new Quaternion(-0.36829783f,0.81329459f,0.23014342f,-0.38722427f), new Quaternion(0.17853484f,0.21767553f,-0.03002367f,0.95908355f), new Quaternion(-0.18332884f,0.61343046f,-0.09421238f,0.76237631f)),
            new Pose(16, new Quaternion(-0.33065573f,0.82603701f,0.21491173f,-0.40266933f), new Quaternion(0.17766910f,0.20083986f,-0.03309159f,0.96280942f), new Quaternion(-0.13785518f,0.59496701f,-0.10004893f,0.78549374f)),
            new Pose(17, new Quaternion(-0.27684287f,0.84245815f,0.24490852f,-0.39197207f), new Quaternion(0.18889461f,0.17282368f,-0.04079986f,0.96580856f), new Quaternion(-0.06067388f,0.55185995f,-0.06333181f,0.82931198f)),
            new Pose(18, new Quaternion(-0.22775018f,0.85508116f,0.32211061f,-0.33646815f), new Quaternion(0.23466311f,0.16758701f,-0.05155875f,0.95613258f), new Quaternion(0.00892074f,0.51618495f,0.00690673f,0.85640283f)),
            new Pose(19, new Quaternion(-0.17914797f,0.86806906f,0.39241575f,-0.24570711f), new Quaternion(0.30097493f,0.17463601f,-0.06264768f,0.93540987f), new Quaternion(0.02528810f,0.49765036f,0.07880710f,0.86341999f)),
            new Pose(20, new Quaternion(-0.15256583f,0.86524472f,0.43290118f,-0.20167255f), new Quaternion(0.32825485f,0.18932716f,-0.06282144f,0.92328622f), new Quaternion(-0.00123820f,0.46236995f,0.11866328f,0.87871014f)),
            new Pose(21, new Quaternion(-0.13575840f,0.86464234f,0.45349020f,-0.16825553f), new Quaternion(0.33928438f,0.20411599f,-0.05935775f,0.91635115f), new Quaternion(-0.03739480f,0.43227529f,0.14025465f,0.88998221f)),
            new Pose(22, new Quaternion(-0.12233036f,0.86838337f,0.45825630f,-0.14472997f), new Quaternion(0.32902894f,0.21817692f,-0.05293800f,0.91724389f), new Quaternion(-0.06866159f,0.40421702f,0.14200084f,0.90096057f)),
            new Pose(23, new Quaternion(-0.12616831f,0.87415887f,0.45077738f,-0.12933512f), new Quaternion(0.29737057f,0.23333326f,-0.04382644f,0.92477326f), new Quaternion(-0.09681789f,0.38032719f,0.12623187f,0.91106698f)),
            new Pose(24, new Quaternion(-0.16897582f,0.88925230f,0.40686830f,-0.12302726f), new Quaternion(0.26895796f,0.25034634f,-0.03523480f,0.92937981f), new Quaternion(-0.13212775f,0.35850562f,0.11749836f,0.91662976f)),
            new Pose(25, new Quaternion(-0.21117595f,0.89979377f,0.35825791f,-0.13201197f), new Quaternion(0.24091827f,0.26382884f,-0.02836974f,0.93356729f), new Quaternion(-0.15624100f,0.33209539f,0.10958618f,0.92373821f)),
            new Pose(26, new Quaternion(-0.21117595f,0.89979377f,0.35825791f,-0.13201197f), new Quaternion(0.24128189f,0.26380392f,-0.02841164f,0.93347915f), new Quaternion(-0.15624072f,0.33209518f,0.10958596f,0.92373835f)),
        };

        internal static Pose StepEnd(MoveId move,float age,Pose readyPose)
        {
            var arc = move==MoveId.DashBack ? rearStep : frontStep;
            float tick = Mathf.Clamp(age,20f,26f);
            int i = Mathf.Min(25,Mathf.FloorToInt(tick));
            return arc[i].Blend(arc[i+1],tick-i).Blend(readyPose,Mathf.Clamp01((tick-24f)/2f));
        }
        // Sweep outside the bent knee and rise in front. Never turn the grip through the spine.
        static readonly Pose[] kickD =
        {
            new Pose(0, new Quaternion(-0.18803003f,0.86385714f,0.45920808f,0.08673801f), new Quaternion(0.40690336f,0.20062200f,-0.07201829f,0.88825325f), new Quaternion(-0.12544035f,0.51119125f,0.12584377f,0.84089926f)),
            new Pose(1, new Quaternion(-0.32003509f,0.84083623f,0.39253011f,0.19102905f), new Quaternion(0.46809464f,0.12506423f,-0.11778011f,0.86681843f), new Quaternion(-0.18970346f,0.64071662f,0.14715584f,0.72927359f)),
            new Pose(2, new Quaternion(-0.46678900f,0.74414100f,0.42109500f,0.22592300f), new Quaternion(0.46410087f,0.08718569f,-0.13847861f,0.87053588f), new Quaternion(-0.22105716f,0.76747229f,0.10811220f,0.59197278f)),
            new Pose(3, new Quaternion(-0.62995551f,0.72215901f,0.17070562f,0.22913320f), new Quaternion(0.57588271f,0.19470184f,-0.08583361f,0.78935600f), new Quaternion(-0.16625559f,0.87005443f,0.12711506f,0.44632514f)),
            new Pose(4, new Quaternion(0.71740531f,-0.65750643f,-0.15967093f,-0.16589187f), new Quaternion(0.63437153f,0.22950659f,-0.05567656f,0.73607038f), new Quaternion(-0.18197066f,0.91393515f,0.12937631f,0.33892622f)),
            new Pose(5, new Quaternion(0.76865015f,-0.60989945f,-0.08685310f,-0.17220962f), new Quaternion(0.48301533f,0.25415853f,-0.04595947f,0.83665247f), new Quaternion(-0.20552927f,0.91106759f,0.12034294f,0.33649834f)),
            new Pose(6, new Quaternion(0.77321845f,-0.60837123f,-0.05764560f,-0.16939498f), new Quaternion(0.32819216f,0.27206440f,-0.03208599f,0.90401402f), new Quaternion(-0.21739802f,0.87272107f,0.11366879f,0.42210833f)),
            new Pose(7, new Quaternion(0.72799298f,-0.63925560f,-0.11720043f,-0.21827177f), new Quaternion(0.21729444f,0.27748983f,-0.02212076f,0.93557105f), new Quaternion(-0.17846642f,0.84455403f,0.05841762f,0.50146346f)),
            new Pose(8, new Quaternion(0.67663579f,-0.64820916f,-0.11392000f,-0.33016834f), new Quaternion(0.18093635f,0.27807498f,-0.01872524f,0.94317851f), new Quaternion(-0.07320079f,0.84758497f,-0.05585602f,0.52261025f)),
            new Pose(9, new Quaternion(0.69023640f,-0.60390490f,-0.09692782f,-0.38662331f), new Quaternion(0.33401353f,0.26338138f,-0.03568047f,0.90431859f), new Quaternion(0.08262189f,0.85595404f,-0.01142417f,0.51028012f)),
            new Pose(10, new Quaternion(0.63538965f,-0.62832705f,-0.20497236f,-0.39933875f), new Quaternion(0.47219943f,0.23524043f,-0.05651348f,0.84764136f), new Quaternion(0.18236857f,0.84487584f,-0.00404617f,0.50290172f)),
            new Pose(11, new Quaternion(-0.54666299f,0.64280999f,0.34979637f,0.40693660f), new Quaternion(0.57564983f,0.20783107f,-0.07624709f,0.78715939f), new Quaternion(0.20546626f,0.83751356f,-0.00402091f,0.50629881f)),
            new Pose(12, new Quaternion(-0.47483970f,0.63554474f,0.44376923f,0.41674814f), new Quaternion(0.63301547f,0.18789987f,-0.09107926f,0.74544592f), new Quaternion(0.18316410f,0.83970059f,0.00458476f,0.51120721f)),
            new Pose(13, new Quaternion(-0.43517249f,0.62692126f,0.49671446f,0.41336349f), new Quaternion(0.66994402f,0.17303291f,-0.10279389f,0.71461041f), new Quaternion(0.16379543f,0.83753021f,0.02696490f,0.52056421f)),
            new Pose(14, new Quaternion(-0.42105777f,0.62335852f,0.51316576f,0.41327401f), new Quaternion(0.67111560f,0.16971861f,-0.10582078f,0.71386372f), new Quaternion(0.15326109f,0.83126323f,0.05082544f,0.53191095f)),
            new Pose(15, new Quaternion(-0.42047101f,0.61873778f,0.52269887f,0.40884420f), new Quaternion(0.66192653f,0.17427616f,-0.10200235f,0.72185636f), new Quaternion(0.13483774f,0.83194341f,0.07764860f,0.53259708f)),
            new Pose(16, new Quaternion(-0.41007941f,0.62065662f,0.52617694f,0.41201706f), new Quaternion(0.63764466f,0.17982515f,-0.09781792f,0.74263305f), new Quaternion(0.10289209f,0.83536965f,0.09246122f,0.53199783f)),
            new Pose(17, new Quaternion(-0.38932667f,0.62463618f,0.53035407f,0.42068866f), new Quaternion(0.60358700f,0.18193651f,-0.09607372f,0.77029324f), new Quaternion(0.06851263f,0.83788428f,0.09468342f,0.53318946f)),
            new Pose(18, new Quaternion(-0.37252432f,0.62659316f,0.54195927f,0.41819468f), new Quaternion(0.57383272f,0.18042335f,-0.09616309f,0.79304229f), new Quaternion(0.04607056f,0.83702764f,0.09134769f,0.53751077f)),
            new Pose(19, new Quaternion(-0.36383388f,0.64112677f,0.53866223f,0.40795143f), new Quaternion(0.54538678f,0.17796776f,-0.09602832f,0.81342443f), new Quaternion(0.03502482f,0.83401318f,0.07673630f,0.54525849f)),
            new Pose(20, new Quaternion(-0.35438429f,0.65556696f,0.53764006f,0.39444506f), new Quaternion(0.52409399f,0.17074394f,-0.09884642f,0.82849344f), new Quaternion(0.02298625f,0.82687211f,0.07342759f,0.55710191f)),
            new Pose(21, new Quaternion(-0.35182133f,0.66822420f,0.53506182f,0.37869119f), new Quaternion(0.51087642f,0.16433183f,-0.10134067f,0.83769350f), new Quaternion(0.01088612f,0.81917604f,0.07523392f,0.56848216f)),
            new Pose(22, new Quaternion(-0.35648075f,0.68718012f,0.52011383f,0.36081374f), new Quaternion(0.49458431f,0.16146306f,-0.10090285f,0.84801807f), new Quaternion(0.00098776f,0.81489994f,0.07070041f,0.57527259f)),
            new Pose(23, new Quaternion(-0.36100658f,0.70719659f,0.50241957f,0.34223064f), new Quaternion(0.47536495f,0.15680567f,-0.10088735f,0.85980340f), new Quaternion(-0.00757416f,0.81135888f,0.06513041f,0.58085922f)),
            new Pose(24, new Quaternion(-0.36060452f,0.72822743f,0.48404506f,0.32457599f), new Quaternion(0.45283950f,0.14917424f,-0.10149389f,0.87314513f), new Quaternion(-0.01614930f,0.80575315f,0.05889736f,0.58909436f)),
            new Pose(25, new Quaternion(-0.35717298f,0.74770517f,0.46861330f,0.30621238f), new Quaternion(0.43028368f,0.14102787f,-0.10161292f,0.88580015f), new Quaternion(-0.02507403f,0.79772707f,0.05374464f,0.60009527f)),
            new Pose(26, new Quaternion(-0.35442761f,0.76409343f,0.45554114f,0.28813983f), new Quaternion(0.41024312f,0.13507622f,-0.10048492f,0.89630228f), new Quaternion(-0.03580880f,0.78848307f,0.05251783f,0.61176307f)),
            new Pose(27, new Quaternion(-0.35243587f,0.77761887f,0.44446728f,0.27119493f), new Quaternion(0.39292482f,0.13285477f,-0.09781150f,0.90465054f), new Quaternion(-0.04730102f,0.77893168f,0.05468682f,0.62292648f)),
            new Pose(28, new Quaternion(-0.34981547f,0.78879805f,0.43564019f,0.25621165f), new Quaternion(0.37769340f,0.13443971f,-0.09375890f,0.91130836f), new Quaternion(-0.05810777f,0.76941788f,0.05860283f,0.63339192f)),
            new Pose(29, new Quaternion(-0.34618931f,0.79765535f,0.42972246f,0.24338756f), new Quaternion(0.36384975f,0.13967304f,-0.08849421f,0.91666438f), new Quaternion(-0.06756664f,0.76040260f,0.06344885f,0.64280391f)),
            new Pose(30, new Quaternion(-0.34100687f,0.80476524f,0.42690307f,0.23199350f), new Quaternion(0.35101570f,0.14782385f,-0.08242233f,0.92094660f), new Quaternion(-0.07660674f,0.75152418f,0.06900452f,0.65159894f)),
            new Pose(31, new Quaternion(-0.33604549f,0.81062539f,0.42529245f,0.22155413f), new Quaternion(0.34005124f,0.15860386f,-0.07595852f,0.92381831f), new Quaternion(-0.08684002f,0.74219300f,0.07562954f,0.66021855f)),
            new Pose(32, new Quaternion(-0.33333695f,0.81516777f,0.42424899f,0.21071493f), new Quaternion(0.33413372f,0.17219920f,-0.06966480f,0.92403945f), new Quaternion(-0.09965759f,0.73174292f,0.08482172f,0.66889905f)),
            new Pose(33, new Quaternion(-0.33364325f,0.81852637f,0.42301318f,0.19939059f), new Quaternion(0.33549024f,0.18816815f,-0.06390368f,0.92084492f), new Quaternion(-0.11608678f,0.71947096f,0.09694640f,0.67785455f)),
            new Pose(34, new Quaternion(-0.33660817f,0.82070525f,0.42137647f,0.18862585f), new Quaternion(0.34258602f,0.20565670f,-0.05833727f,0.91484256f), new Quaternion(-0.13625933f,0.70608307f,0.11054408f,0.68604672f)),
            new Pose(35, new Quaternion(-0.34120646f,0.82172463f,0.41955026f,0.17978977f), new Quaternion(0.35374484f,0.22304332f,-0.05296146f,0.90681384f), new Quaternion(-0.15819280f,0.69370846f,0.12353076f,0.69172520f)),
            new Pose(36, new Quaternion(-0.34492641f,0.82207060f,0.41823126f,0.17409281f), new Quaternion(0.36694521f,0.23728481f,-0.04853498f,0.89816006f), new Quaternion(-0.17747592f,0.68521370f,0.13398167f,0.69356571f)),
            new Pose(37, new Quaternion(-0.34386410f,0.82282159f,0.41895465f,0.17087746f), new Quaternion(0.37996934f,0.24501040f,-0.04634371f,0.89075556f), new Quaternion(-0.18844395f,0.68193049f,0.14113537f,0.69248862f)),
            new Pose(38, new Quaternion(-0.33471028f,0.82538781f,0.42392666f,0.16428686f), new Quaternion(0.39129768f,0.24625721f,-0.04660234f,0.88547825f), new Quaternion(-0.18904629f,0.67841511f,0.14626561f,0.69470915f)),
            new Pose(39, new Quaternion(-0.31620819f,0.83189395f,0.43316057f,0.14260699f), new Quaternion(0.39765381f,0.24677289f,-0.04678868f,0.88248819f), new Quaternion(-0.18499644f,0.65943963f,0.15243663f,0.71251580f)),
            new Pose(40, new Quaternion(-0.28757788f,0.84230919f,0.44484677f,0.09962700f), new Quaternion(0.39376608f,0.24918255f,-0.04545439f,0.88362335f), new Quaternion(-0.17730257f,0.61540774f,0.16320810f,0.75046667f)),
            new Pose(41, new Quaternion(-0.25578672f,0.85374619f,0.45098816f,0.04796129f), new Quaternion(0.37368513f,0.25328303f,-0.04237528f,0.89129763f), new Quaternion(-0.16361489f,0.55566330f,0.17911016f,0.79522828f)),
            new Pose(42, new Quaternion(-0.23429871f,0.86717176f,0.43852793f,0.02846942f), new Quaternion(0.33891850f,0.25031249f,-0.04094431f,0.90598094f), new Quaternion(-0.14193705f,0.52745996f,0.19669455f,0.81421810f)),
            new Pose(43, new Quaternion(-0.21993743f,0.89034433f,0.39773081f,0.02692034f), new Quaternion(0.28615891f,0.23931491f,-0.03949151f,0.92697458f), new Quaternion(-0.13065718f,0.52070653f,0.18614684f,0.82288685f)),
            new Pose(44, new Quaternion(-0.20997099f,0.91272396f,0.34904399f,0.03186600f), new Quaternion(0.23066200f,0.22647485f,-0.03597635f,0.94562672f), new Quaternion(-0.13188816f,0.52171055f,0.14868601f,0.82964817f)),
            new Pose(45, new Quaternion(-0.21130991f,0.91190360f,0.34975185f,0.03812598f), new Quaternion(0.23037893f,0.21933269f,-0.03771484f,0.94731004f), new Quaternion(-0.13144500f,0.51921410f,0.14974908f,0.83109214f)),
        };
        // Keep the guard on the outside of the support leg. Dip under the
        // free sleeve as the hips pass, then let the elbow open through the
        // heel strike. Unwind the hilt above the belt as the foot lands.
        // The point sinks as the hips turn and rises toward the guard as the leg lands.
        static readonly Pose[] kickB =
        {
            new Pose(0, new Quaternion(-0.15403193f,0.85397364f,0.49545379f,0.03909898f), new Quaternion(0.40494994f,0.23037836f,-0.05482654f,0.88313952f), new Quaternion(-0.11618623f,0.51130400f,0.11851893f,0.84322135f)),
            new Pose(1, new Quaternion(-0.07989024f,0.80637730f,0.57281230f,0.12352845f), new Quaternion(0.39337999f,0.24055467f,-0.04928350f,0.88597786f), new Quaternion(-0.09330283f,0.62497333f,0.06714644f,0.77213618f)),
            new Pose(2, new Quaternion(-0.00470950f,0.78271335f,0.60167142f,0.15915130f), new Quaternion(0.47864100f,0.21786458f,-0.06657632f,0.84794187f), new Quaternion(-0.14182864f,0.71486760f,-0.02451164f,0.68428659f)),
            new Pose(3, new Quaternion(-0.02881967f,0.80364688f,0.56538321f,0.18347465f), new Quaternion(0.56302683f,0.19475419f,-0.08541612f,0.79860859f), new Quaternion(-0.16146571f,0.77195832f,-0.05530453f,0.61233209f)),
            new Pose(4, new Quaternion(-0.10098109f,0.80177886f,0.54718013f,0.21805364f), new Quaternion(0.48577873f,0.22404674f,-0.06344798f,0.84249417f), new Quaternion(-0.16844984f,0.82090635f,-0.00583354f,0.54562202f)),
            new Pose(5, new Quaternion(-0.11105102f,0.82412782f,0.55011509f,0.07651394f), new Quaternion(0.36742044f,0.20984947f,-0.05994220f,0.90408647f), new Quaternion(-0.16869871f,0.77018682f,0.08675636f,0.60895512f)),
            new Pose(6, new Quaternion(-0.15097866f,0.82132575f,0.54787480f,-0.04962532f), new Quaternion(0.27441084f,0.19492870f,-0.05145820f,0.94024122f), new Quaternion(-0.17919312f,0.71146871f,0.17194365f,0.65737164f)),
            new Pose(7, new Quaternion(-0.15301280f,0.80663605f,0.54976485f,-0.15389600f), new Quaternion(0.21704213f,0.17072340f,-0.04712046f,0.95996140f), new Quaternion(-0.16951768f,0.65456944f,0.19005228f,0.71181651f)),
            new Pose(8, new Quaternion(-0.17236309f,0.79805625f,0.53568726f,-0.21549093f), new Quaternion(0.18572415f,0.15630753f,-0.04346242f,0.96911584f), new Quaternion(-0.16887375f,0.60834005f,0.18340779f,0.75350224f)),
            new Pose(9, new Quaternion(-0.19600172f,0.80057522f,0.50811024f,-0.24997327f), new Quaternion(0.17643073f,0.15093753f,-0.04237155f,0.97174828f), new Quaternion(-0.17204805f,0.56869161f,0.17628783f,0.78480056f)),
            new Pose(10, new Quaternion(-0.20704658f,0.80144167f,0.49131344f,-0.27098720f), new Quaternion(0.18145511f,0.15128693f,-0.04347986f,0.97071922f), new Quaternion(-0.17789644f,0.53311396f,0.16969707f,0.80953398f)),
            new Pose(11, new Quaternion(-0.21082987f,0.80254071f,0.48513429f,-0.27590558f), new Quaternion(0.18965816f,0.16027760f,-0.04353975f,0.96770097f), new Quaternion(-0.18764423f,0.50255572f,0.16166197f,0.82830719f)),
            new Pose(12, new Quaternion(-0.21379063f,0.80637223f,0.48481864f,-0.26269428f), new Quaternion(0.19178987f,0.17720441f,-0.04049468f,0.96445602f), new Quaternion(-0.20062578f,0.47855634f,0.15260148f,0.84109804f)),
            new Pose(13, new Quaternion(-0.20627575f,0.80753252f,0.49247142f,-0.25062609f), new Quaternion(0.19303455f,0.19420613f,-0.03720502f,0.96106057f), new Quaternion(-0.20660656f,0.45691581f,0.14228037f,0.85340375f)),
            new Pose(14, new Quaternion(-0.20271210f,0.81110627f,0.49938695f,-0.22721598f), new Quaternion(0.18532614f,0.21348631f,-0.03194135f,0.95867490f), new Quaternion(-0.21386125f,0.44247668f,0.13313690f,0.86066969f)),
            new Pose(15, new Quaternion(-0.19738304f,0.81426069f,0.50710318f,-0.20215302f), new Quaternion(0.17987920f,0.23241766f,-0.02740183f,0.95544474f), new Quaternion(-0.21916829f,0.43342627f,0.12655190f,0.86492286f)),
            new Pose(16, new Quaternion(-0.18964191f,0.81757499f,0.51400102f,-0.17722877f), new Quaternion(0.17978221f,0.24969113f,-0.02406727f,0.95118529f), new Quaternion(-0.22325164f,0.42992060f,0.11980296f,0.86658769f)),
            new Pose(17, new Quaternion(-0.18081206f,0.82081054f,0.51973743f,-0.15313411f), new Quaternion(0.18015773f,0.26258091f,-0.02163211f,0.94769537f), new Quaternion(-0.22770524f,0.43219477f,0.10726734f,0.86593979f)),
            new Pose(18, new Quaternion(-0.17343490f,0.82227155f,0.52502042f,-0.13469740f), new Quaternion(0.18171907f,0.26916996f,-0.02052344f,0.94557099f), new Quaternion(-0.23274786f,0.43715970f,0.09130303f,0.86393494f)),
            new Pose(19, new Quaternion(-0.17186115f,0.81915839f,0.53189275f,-0.12858220f), new Quaternion(0.18137985f,0.26966296f,-0.02039289f,0.94549848f), new Quaternion(-0.23567339f,0.43759859f,0.08163670f,0.86388713f)),
            new Pose(20, new Quaternion(-0.17313498f,0.81240885f,0.54170109f,-0.12874810f), new Quaternion(0.18066682f,0.27040433f,-0.02017577f,0.94542791f), new Quaternion(-0.23774719f,0.43521155f,0.07688438f,0.86496010f)),
            new Pose(21, new Quaternion(-0.17585294f,0.80433206f,0.55124502f,-0.13510963f), new Quaternion(0.18037414f,0.27092618f,-0.02004600f,0.94533715f), new Quaternion(-0.24000659f,0.43235576f,0.07433642f,0.86599044f)),
            new Pose(22, new Quaternion(-0.17708003f,0.79731653f,0.55903423f,-0.14286268f), new Quaternion(0.18034825f,0.27050917f,-0.02012383f,0.94545985f), new Quaternion(-0.24091755f,0.43559642f,0.07478290f,0.86407292f)),
            new Pose(23, new Quaternion(-0.16460117f,0.79419966f,0.57079557f,-0.12785059f), new Quaternion(0.18034214f,0.26780545f,-0.02064372f,0.94621921f), new Quaternion(-0.23581633f,0.47005433f,0.08036484f,0.84674736f)),
            new Pose(24, new Quaternion(-0.15598206f,0.79127889f,0.57774553f,-0.12552852f), new Quaternion(0.17998178f,0.25395045f,-0.02322392f,0.95004020f), new Quaternion(-0.22818868f,0.50439477f,0.08777925f,0.82813685f)),
            new Pose(25, new Quaternion(-0.15389070f,0.78497376f,0.58463809f,-0.13539628f), new Quaternion(0.17966476f,0.23846070f,-0.02602056f,0.95403354f), new Quaternion(-0.21951171f,0.52658408f,0.09459954f,0.81582764f)),
            new Pose(26, new Quaternion(-0.16881418f,0.77357178f,0.58763966f,-0.16663767f), new Quaternion(0.17929696f,0.22153309f,-0.02900658f,0.95808888f), new Quaternion(-0.21082407f,0.52597005f,0.10471173f,0.81727852f)),
            new Pose(27, new Quaternion(-0.18338617f,0.75940675f,0.59024708f,-0.20317305f), new Quaternion(0.17896916f,0.21390376f,-0.03016785f,0.95984641f), new Quaternion(-0.18475443f,0.51224162f,0.12041778f,0.83004450f)),
            new Pose(28, new Quaternion(-0.18787882f,0.74647113f,0.59576207f,-0.22923778f), new Quaternion(0.17909935f,0.21726863f,-0.02929656f,0.95909305f), new Quaternion(-0.14323296f,0.49884985f,0.13756454f,0.84362856f)),
            new Pose(29, new Quaternion(-0.17995234f,0.73914856f,0.60475363f,-0.23568965f), new Quaternion(0.17937465f,0.22558543f,-0.02753372f,0.95717179f), new Quaternion(-0.09531022f,0.49839736f,0.15041648f,0.84846386f)),
            new Pose(30, new Quaternion(-0.16526320f,0.73581228f,0.61641736f,-0.22649062f), new Quaternion(0.17968635f,0.23611823f,-0.02541905f,0.95462813f), new Quaternion(-0.05347283f,0.50724409f,0.15358062f,0.84631973f)),
            new Pose(31, new Quaternion(-0.15337757f,0.73295254f,0.62953945f,-0.20720999f), new Quaternion(0.17993290f,0.24530722f,-0.02363804f,0.95230760f), new Quaternion(-0.03055558f,0.52185189f,0.14596519f,0.83989947f)),
            new Pose(32, new Quaternion(-0.15099023f,0.72948310f,0.64159991f,-0.18277284f), new Quaternion(0.18006362f,0.25076938f,-0.02265346f,0.95088308f), new Quaternion(-0.02903063f,0.53866617f,0.13287260f,0.83146909f)),
            new Pose(33, new Quaternion(-0.15861782f,0.72659546f,0.65005691f,-0.15596616f), new Quaternion(0.18011189f,0.25336881f,-0.02229945f,0.95019298f), new Quaternion(-0.04305768f,0.55367614f,0.11949885f,0.82298772f)),
            new Pose(34, new Quaternion(-0.17064926f,0.72802977f,0.65202085f,-0.12538060f), new Quaternion(0.18017727f,0.25723331f,-0.02177172f,0.94915392f), new Quaternion(-0.06019415f,0.56453347f,0.11009936f,0.81581662f)),
            new Pose(35, new Quaternion(-0.18068399f,0.73560936f,0.64592689f,-0.09492421f), new Quaternion(0.18024784f,0.26202181f,-0.02110614f,0.94784483f), new Quaternion(-0.07152069f,0.57023453f,0.10318474f,0.81183144f)),
            new Pose(36, new Quaternion(-0.18549030f,0.74801961f,0.63332760f,-0.07040010f), new Quaternion(0.18025359f,0.26358881f,-0.02105096f,0.94741039f), new Quaternion(-0.07597443f,0.57204457f,0.09498007f,0.81115453f)),
            new Pose(37, new Quaternion(-0.18447755f,0.76367755f,0.61635783f,-0.05355045f), new Quaternion(0.18024264f,0.26381049f,-0.02121552f,0.94734710f), new Quaternion(-0.07627795f,0.56894121f,0.08336686f,0.81457813f)),
            new Pose(38, new Quaternion(-0.17441744f,0.78354145f,0.59456868f,-0.04614588f), new Quaternion(0.18016363f,0.26198818f,-0.02169664f,0.94785680f), new Quaternion(-0.06265449f,0.56184120f,0.07457303f,0.82149117f)),
            new Pose(39, new Quaternion(-0.14262296f,0.80396758f,0.57520133f,-0.04937864f), new Quaternion(0.21481069f,0.25631769f,-0.02680275f,0.94203993f), new Quaternion(-0.02104962f,0.55192016f,0.08134295f,0.82965316f)),
            new Pose(40, new Quaternion(-0.14488899f,0.81091496f,0.56475397f,-0.04977000f), new Quaternion(0.21378296f,0.25168903f,-0.02775240f,0.94349313f), new Quaternion(-0.03078551f,0.54962453f,0.06898202f,0.83198955f)),
            new Pose(41, new Quaternion(-0.15214899f,0.81441897f,0.55764098f,-0.05107800f), new Quaternion(0.21387749f,0.24958113f,-0.02824915f,0.94401677f), new Quaternion(-0.04219597f,0.54938836f,0.05837273f,0.83245694f)),
        };
        internal const float BraceSeconds = 3f / 60f;
        internal const float ChestSeconds = 4f / 60f;
        internal const float LowerSeconds = 10f / 60f;

        static Pose Stance(float brace, float rest, float elbowFollow)
        {
            // Ease to zero speed at either end without bunching the three
            // frames of a fast catch into one. Reversing retraces the same arc.
            float x = 2f * brace - 1f;
            float t = brace + brace * (1f - brace) * x * x * x;
            float bend = t * (1f - t);
            Pose low = ready[0].Blend(relaxed, rest);
            // Fold the elbow first. The wrist finishes last and never drives
            // the sword independently of the fingers.
            Quaternion upper = Quaternion.Slerp(low.arm, guard.arm, t - .12f * bend);
            Quaternion fore = Quaternion.Slerp(low.elbow, guard.elbow, t + .32f * bend);
            Quaternion hand = Quaternion.Slerp(low.wrist, guard.wrist, t - .19f * bend);
            Vector3 hinge = new Vector3(.925f, 0f, -.38f);
            return new Pose(0, upper, Quaternion.AngleAxis(elbowFollow, hinge) * fore, hand);
        }


        // Body turns during a tumble. Carry the sword along a single continuous
        // shoulder path using the live facing. Both throws share the lift up
        // to the side switch. The elbow and wrist are still bone-local.
        internal static bool TryCarry(MoveId move, int age, out Pose pose)
        {
            Pose[] arc = move switch
            {
                MoveId.RollForward => rollOut,
                MoveId.RollBack => rollAway,
                MoveId.ThrowForward or MoveId.ThrowBack => cast,
                _ => null
            };
            if (arc != null && (uint)age < (uint)arc.Length)
            {
                pose = arc[age];
                return true;
            }
            pose = default;
            return false;
        }

        static readonly Pose[] rollOut =
        {
            new Pose(0, new Quaternion(-0.14397902f,0.91663095f,0.35184617f,-0.12353955f), new Quaternion(0.23943078f,0.24935047f,-0.03225734f,0.93779353f), new Quaternion(-0.16608236f,0.36582926f,0.10726973f,0.90943873f)),
            new Pose(1, new Quaternion(-0.04596251f,0.92735395f,0.33227156f,-0.16582436f), new Quaternion(0.26924022f,0.24741481f,-0.03612601f,0.93004867f), new Quaternion(-0.13970661f,0.35520887f,0.10207537f,0.91863450f)),
            new Pose(2, new Quaternion(0.16423017f,0.88114342f,0.38529215f,-0.21946453f), new Quaternion(0.38308715f,0.23703142f,-0.05106148f,0.89132097f), new Quaternion(-0.02210909f,0.31820697f,0.12305442f,0.93974099f)),
            new Pose(3, new Quaternion(0.29363462f,0.80105144f,0.45015320f,-0.26354772f), new Quaternion(0.46450094f,0.22711233f,-0.06169972f,0.85372830f), new Quaternion(0.03136936f,0.30893752f,0.15195439f,0.93834079f)),
            new Pose(4, new Quaternion(0.33554031f,0.80379577f,0.39642075f,-0.29013042f), new Quaternion(0.52562712f,0.21796980f,-0.06972220f,0.81935591f), new Quaternion(-0.00307182f,0.34631815f,0.16158118f,0.92409189f)),
            new Pose(5, new Quaternion(0.33212446f,0.85268293f,0.27160918f,-0.29808322f), new Quaternion(0.58366943f,0.20783558f,-0.07732674f,0.78112415f), new Quaternion(-0.02493992f,0.40336244f,0.16375051f,0.89992362f)),
            new Pose(6, new Quaternion(0.26356147f,0.90829986f,0.10277606f,-0.30816198f), new Quaternion(0.61158772f,0.20238640f,-0.08098273f,0.76055375f), new Quaternion(-0.03021679f,0.46508405f,0.13650047f,0.87415753f)),
            new Pose(7, new Quaternion(0.19476417f,0.91356402f,-0.08748083f,-0.34614275f), new Quaternion(0.59249388f,0.18660519f,-0.09340770f,0.77807744f), new Quaternion(-0.06909031f,0.49243649f,-0.00399296f,0.86759258f)),
            new Pose(8, new Quaternion(0.10934997f,0.83306906f,-0.35685591f,-0.40827978f), new Quaternion(0.64269327f,0.12059072f,-0.15078289f,0.74139582f), new Quaternion(-0.19553805f,0.46520696f,-0.12769366f,0.85383938f)),
            new Pose(9, new Quaternion(-0.15063228f,0.79211363f,-0.33330814f,-0.48864261f), new Quaternion(0.53735270f,0.15258085f,-0.11353551f,0.82163304f), new Quaternion(-0.19418128f,0.52044215f,-0.07052137f,0.82852902f)),
            new Pose(10, new Quaternion(-0.39576086f,0.75273111f,-0.21474310f,-0.48026515f), new Quaternion(0.39465398f,0.19172348f,-0.07241661f,0.89568196f), new Quaternion(-0.18446204f,0.59817822f,-0.02855223f,0.77932108f)),
            new Pose(11, new Quaternion(-0.58923782f,0.70714390f,-0.03153350f,-0.38955350f), new Quaternion(0.23985466f,0.23362704f,-0.03639010f,0.94157523f), new Quaternion(-0.23037124f,0.68240009f,0.00453143f,0.69371369f)),
            new Pose(12, new Quaternion(-0.58574016f,0.70702322f,0.20398064f,-0.33973302f), new Quaternion(0.24542265f,0.24916583f,-0.03298660f,0.93626705f), new Quaternion(-0.21762079f,0.73936756f,0.08393189f,0.63161083f)),
            new Pose(13, new Quaternion(-0.43025130f,0.69105536f,0.45546091f,-0.36039099f), new Quaternion(0.34194205f,0.24141315f,-0.04559723f,0.90703705f), new Quaternion(-0.15886460f,0.75162443f,0.17299213f,0.61635743f)),
            new Pose(14, new Quaternion(-0.30515862f,0.65090212f,0.60467749f,-0.34288448f), new Quaternion(0.40483956f,0.23482760f,-0.05380269f,0.88208061f), new Quaternion(-0.16137164f,0.75026832f,0.16897444f,0.61846930f)),
            new Pose(15, new Quaternion(-0.24337439f,0.66942986f,0.61674317f,-0.33505286f), new Quaternion(0.40531423f,0.23467264f,-0.05391114f,0.88189723f), new Quaternion(-0.16237401f,0.69445403f,0.12187721f,0.69030010f)),
            new Pose(16, new Quaternion(-0.21771797f,0.71228748f,0.57750361f,-0.33426788f), new Quaternion(0.39198857f,0.23615271f,-0.05218310f,0.88761128f), new Quaternion(-0.14144777f,0.61373178f,0.09399991f,0.77103168f)),
            new Pose(17, new Quaternion(-0.20008856f,0.76004617f,0.52468426f,-0.32710981f), new Quaternion(0.36738159f,0.23877487f,-0.04897054f,0.89756293f), new Quaternion(-0.12221209f,0.53422499f,0.08081181f,0.83254869f)),
            new Pose(18, new Quaternion(-0.17905190f,0.79594395f,0.48347922f,-0.31727195f), new Quaternion(0.31306704f,0.24164981f,-0.04264672f,0.91748333f), new Quaternion(-0.10517065f,0.46593937f,0.06317496f,0.87626969f)),
            new Pose(19, new Quaternion(-0.17893395f,0.81914949f,0.45698312f,-0.29688918f), new Quaternion(0.29852975f,0.24507043f,-0.03998235f,0.92153236f), new Quaternion(-0.09464164f,0.41571835f,0.07242267f,0.90165191f)),
            new Pose(20, new Quaternion(-0.18365935f,0.84122119f,0.43178113f,-0.26866560f), new Quaternion(0.31616169f,0.24353493f,-0.04230691f,0.91593812f), new Quaternion(-0.08701795f,0.37965599f,0.08881937f,0.91673351f)),
            new Pose(21, new Quaternion(-0.19625833f,0.86318556f,0.40427245f,-0.23012421f), new Quaternion(0.33643532f,0.24182310f,-0.04491832f,0.90901881f), new Quaternion(-0.09340900f,0.35563612f,0.10572859f,0.92391513f)),
            new Pose(22, new Quaternion(-0.20528927f,0.87802534f,0.38553890f,-0.19567212f), new Quaternion(0.33156926f,0.24226773f,-0.04428388f,0.91071791f), new Quaternion(-0.10310884f,0.34355489f,0.11033358f,0.92691159f)),
            new Pose(23, new Quaternion(-0.20563765f,0.88789015f,0.37596480f,-0.16737594f), new Quaternion(0.32130809f,0.24320835f,-0.04293617f,0.91420309f), new Quaternion(-0.10723537f,0.33827561f,0.10992486f,0.92843240f)),
            new Pose(24, new Quaternion(-0.20621762f,0.89299977f,0.37340804f,-0.14349961f), new Quaternion(0.31493949f,0.24377853f,-0.04209899f,0.91630389f), new Quaternion(-0.11144388f,0.33955477f,0.11175721f,0.92725032f)),
            new Pose(25, new Quaternion(-0.20497303f,0.89593404f,0.37388846f,-0.12448164f), new Quaternion(0.30825436f,0.24431769f,-0.04123609f,0.91847031f), new Quaternion(-0.11514655f,0.34475862f,0.11272010f,0.92475778f)),
            new Pose(26, new Quaternion(-0.20394276f,0.89792664f,0.37393260f,-0.11094825f), new Quaternion(0.29970756f,0.24506956f,-0.04010498f,0.92114487f), new Quaternion(-0.12134216f,0.35151256f,0.11359606f,0.92130936f)),
            new Pose(27, new Quaternion(-0.20654884f,0.89694957f,0.37669401f,-0.10450198f), new Quaternion(0.29162318f,0.24573346f,-0.03904453f,0.92360517f), new Quaternion(-0.13108016f,0.35899940f,0.11665873f,0.91669415f)),
            new Pose(28, new Quaternion(-0.20657837f,0.89617295f,0.37867166f,-0.10395763f), new Quaternion(0.28524798f,0.24637026f,-0.03816873f,0.92546120f), new Quaternion(-0.14082180f,0.36348555f,0.12049102f,0.91297831f)),
            new Pose(29, new Quaternion(-0.20063168f,0.89695897f,0.37959250f,-0.10545651f), new Quaternion(0.28063922f,0.24717688f,-0.03742822f,0.92668460f), new Quaternion(-0.14711638f,0.36531801f,0.12345643f,0.91085566f)),
        };

        static readonly Pose[] rollAway =
        {
            new Pose(0, new Quaternion(-0.12871453f,0.84558907f,0.42671262f,-0.29381633f), new Quaternion(0.25492050f,0.24860862f,-0.03420422f,0.93383048f), new Quaternion(-0.01897808f,0.44019327f,0.06000627f,0.89569468f)),
            new Pose(1, new Quaternion(-0.11676782f,0.78853121f,0.47112049f,-0.37766293f), new Quaternion(0.28589529f,0.24612809f,-0.03831336f,0.92531991f), new Quaternion(0.01091758f,0.46937292f,0.03082295f,0.88239436f)),
            new Pose(2, new Quaternion(-0.22854943f,0.66154447f,0.57984972f,-0.41701123f), new Quaternion(0.39139375f,0.23629424f,-0.05207169f,0.88784261f), new Quaternion(-0.07371981f,0.55586230f,0.12195405f,0.81896868f)),
            new Pose(3, new Quaternion(-0.35739403f,0.62287181f,0.56391065f,-0.40780509f), new Quaternion(0.34884693f,0.24072608f,-0.04650869f,0.90454061f), new Quaternion(-0.15748645f,0.61738581f,0.13085835f,0.75954517f)),
            new Pose(4, new Quaternion(-0.50026002f,0.62915366f,0.46468271f,-0.37145063f), new Quaternion(0.27915977f,0.24672241f,-0.03740902f,0.92725317f), new Quaternion(-0.19544494f,0.64047133f,0.12679785f,0.73179236f)),
            new Pose(5, new Quaternion(0.63047513f,-0.61471565f,-0.30882242f,0.35951981f), new Quaternion(0.21594954f,0.25101753f,-0.02913035f,0.94313701f), new Quaternion(-0.20271079f,0.62350686f,0.11594724f,0.74612584f)),
            new Pose(6, new Quaternion(0.72921943f,-0.54901923f,-0.10057532f,0.39585542f), new Quaternion(0.20472149f,0.24254586f,-0.02966667f,0.94782936f), new Quaternion(-0.21385620f,0.55343429f,0.09972216f,0.79876874f)),
            new Pose(7, new Quaternion(0.75174629f,-0.47421765f,0.18800512f,0.41791053f), new Quaternion(0.20254760f,0.21133018f,-0.03618600f,0.95551274f), new Quaternion(-0.23201506f,0.46059729f,0.04543073f,0.85554380f)),
            new Pose(8, new Quaternion(0.61454138f,-0.45824400f,0.41823829f,0.48726591f), new Quaternion(0.22927957f,0.17410985f,-0.04978729f,0.95636701f), new Quaternion(-0.17965579f,0.34743292f,0.03206037f,0.91977513f)),
            new Pose(9, new Quaternion(0.42030540f,-0.41921160f,0.56210350f,0.57588598f), new Quaternion(0.28699438f,0.14483675f,-0.07051271f,0.94429047f), new Quaternion(-0.15361558f,0.21480275f,0.10391086f,0.95888715f)),
            new Pose(10, new Quaternion(0.23733772f,-0.36028168f,0.64765590f,0.62802050f), new Quaternion(0.33542036f,0.12930948f,-0.08721568f,0.92906709f), new Quaternion(-0.13309897f,0.10004821f,0.16641311f,0.97189593f)),
            new Pose(11, new Quaternion(-0.01222342f,-0.35464573f,0.65237382f,0.66969052f), new Quaternion(0.47724546f,0.11263916f,-0.12800658f,0.86206931f), new Quaternion(-0.13425252f,0.01851759f,0.19029295f,0.97232811f)),
            new Pose(12, new Quaternion(-0.27751058f,-0.35560578f,0.60599971f,0.65520741f), new Quaternion(0.60377510f,0.09595410f,-0.16601620f,0.77374870f), new Quaternion(-0.10616259f,-0.03379621f,0.15311564f,0.98190780f)),
            new Pose(13, new Quaternion(-0.54001969f,-0.36488191f,0.49310432f,0.57627082f), new Quaternion(0.69024549f,0.09224938f,-0.18324893f,0.69388114f), new Quaternion(-0.01176267f,-0.04449470f,0.07775557f,0.99590960f)),
            new Pose(14, new Quaternion(0.63500597f,0.51348605f,-0.26142851f,-0.51454313f), new Quaternion(0.70351728f,0.14750240f,-0.12736836f,0.68343528f), new Quaternion(0.08341842f,0.06714192f,-0.00727334f,0.99422353f)),
            new Pose(15, new Quaternion(0.53762836f,0.66327514f,-0.02231837f,-0.52011895f), new Quaternion(0.64987012f,0.19246005f,-0.08755723f,0.73004225f), new Quaternion(0.09750955f,0.19204751f,0.04369490f,0.97555133f)),
            new Pose(16, new Quaternion(0.37927394f,0.73890863f,0.09755733f,-0.54831367f), new Quaternion(0.62670876f,0.19924054f,-0.08298180f,0.74876789f), new Quaternion(0.03340545f,0.28502251f,0.07303133f,0.95515060f)),
            new Pose(17, new Quaternion(0.18473742f,0.78527795f,0.09918462f,-0.58255732f), new Quaternion(0.54349023f,0.21466926f,-0.07229457f,0.80827531f), new Quaternion(0.00409671f,0.32636593f,0.07428508f,0.94231111f)),
            new Pose(18, new Quaternion(0.04361247f,0.80186229f,0.07590334f,-0.59106134f), new Quaternion(0.48713604f,0.21975084f,-0.06708611f,0.84256009f), new Quaternion(0.01249378f,0.34345767f,0.06512786f,0.93682394f)),
            new Pose(19, new Quaternion(-0.02205487f,0.80249940f,0.04292235f,-0.59469822f), new Quaternion(0.42695545f,0.22008140f,-0.06267309f,0.87484016f), new Quaternion(0.05357382f,0.36082992f,0.01792995f,0.93091897f)),
            new Pose(20, new Quaternion(-0.02612135f,0.82453941f,-0.01695698f,-0.56494681f), new Quaternion(0.40889184f,0.19803702f,-0.07138799f,0.88797104f), new Quaternion(0.07852748f,0.39317514f,-0.06808332f,0.91357069f)),
            new Pose(21, new Quaternion(0.00446285f,0.87434712f,-0.04575691f,-0.48311852f), new Quaternion(0.47491324f,0.16438220f,-0.09771801f,0.85900355f), new Quaternion(0.00554469f,0.46116747f,-0.17070638f,0.87071991f)),
            new Pose(22, new Quaternion(-0.15663088f,0.91274402f,0.05449823f,-0.37335649f), new Quaternion(0.45330077f,0.17374170f,-0.08948406f,0.86966939f), new Quaternion(-0.06524882f,0.58267964f,-0.09863173f,0.80405150f)),
            new Pose(23, new Quaternion(-0.35044344f,0.89290035f,0.16578999f,-0.22898044f), new Quaternion(0.36161116f,0.22471067f,-0.05417602f,0.90322060f), new Quaternion(-0.13928792f,0.68700537f,-0.01142153f,0.71308628f)),
            new Pose(24, new Quaternion(-0.44535164f,0.84594761f,0.28447603f,-0.07146991f), new Quaternion(0.24112899f,0.24963050f,-0.03237778f,0.93727963f), new Quaternion(-0.21790369f,0.74613891f,0.08674907f,0.62311260f)),
            new Pose(25, new Quaternion(-0.34439648f,0.83160792f,0.43337073f,-0.04482344f), new Quaternion(0.20568878f,0.25174719f,-0.02775689f,0.94527511f), new Quaternion(-0.17909439f,0.67817618f,0.15212867f,0.69631827f)),
            new Pose(26, new Quaternion(-0.28287193f,0.84559633f,0.44001441f,-0.10647835f), new Quaternion(0.23276174f,0.24998468f,-0.03133147f,0.93933379f), new Quaternion(-0.14730949f,0.55239257f,0.12802236f,0.81041510f)),
            new Pose(27, new Quaternion(-0.23825100f,0.87018181f,0.40635849f,-0.14454361f), new Quaternion(0.26556244f,0.24788648f,-0.03558572f,0.93100083f), new Quaternion(-0.13212858f,0.44051361f,0.11489921f,0.88050438f)),
            new Pose(28, new Quaternion(-0.21178349f,0.88939962f,0.38380850f,-0.12964224f), new Quaternion(0.27989284f,0.24717202f,-0.03735008f,0.92691475f), new Quaternion(-0.13596690f,0.38506040f,0.11800690f,0.90516068f)),
            new Pose(29, new Quaternion(-0.19947842f,0.89837542f,0.37849920f,-0.09933946f), new Quaternion(0.28217481f,0.24674139f,-0.03772613f,0.92632219f), new Quaternion(-0.14802688f,0.35990332f,0.12377818f,0.91281795f)),
        };

        static readonly Pose[] cast =
        {
            new Pose(0, new Quaternion(-0.19309812f,0.87240858f,0.44258437f,-0.07573279f), new Quaternion(0.20933549f,0.25139766f,-0.02826569f,0.94455223f), new Quaternion(-0.15108021f,0.36879039f,0.10341763f,0.91130303f)),
            new Pose(1, new Quaternion(-0.29625887f,0.83045808f,0.46918382f,-0.04936204f), new Quaternion(0.21385842f,0.25111645f,-0.02886217f,0.94359530f), new Quaternion(-0.19051335f,0.37917179f,0.13454375f,0.89545039f)),
            new Pose(2, new Quaternion(-0.32323605f,0.80235904f,0.49413976f,-0.08697308f), new Quaternion(0.23723610f,0.24623969f,-0.03280487f,0.93915328f), new Quaternion(-0.18902428f,0.36232189f,0.13625951f,0.90245555f)),
            new Pose(3, new Quaternion(-0.29100911f,0.81059731f,0.49454372f,-0.11692821f), new Quaternion(0.27748940f,0.24498701f,-0.03775561f,0.92820015f), new Quaternion(-0.15098812f,0.34259180f,0.13303605f,0.91767906f)),
            new Pose(4, new Quaternion(-0.25513489f,0.83392108f,0.47368614f,-0.12289527f), new Quaternion(0.29428179f,0.24367235f,-0.03998984f,0.92326747f), new Quaternion(-0.13081788f,0.32463125f,0.12813855f,0.92794490f)),
            new Pose(5, new Quaternion(-0.23814155f,0.84194558f,0.46866357f,-0.12153478f), new Quaternion(0.29512570f,0.24467635f,-0.03975432f,0.92274260f), new Quaternion(-0.12326502f,0.31492600f,0.12791273f,0.93234419f)),
            new Pose(6, new Quaternion(-0.23638944f,0.84236353f,0.47050650f,-0.11474901f), new Quaternion(0.28782930f,0.24600076f,-0.03855880f,0.92474382f), new Quaternion(-0.12530689f,0.31279563f,0.13087947f,0.93237741f)),
            new Pose(7, new Quaternion(-0.24080918f,0.83747215f,0.47837159f,-0.10868281f), new Quaternion(0.27808325f,0.24675133f,-0.03728432f,0.92757391f), new Quaternion(-0.12945605f,0.31518735f,0.13409625f,0.93054622f)),
            new Pose(8, new Quaternion(-0.24355915f,0.83542105f,0.48193017f,-0.10243982f), new Quaternion(0.26967592f,0.24735199f,-0.03619210f,0.92993657f), new Quaternion(-0.13400746f,0.31906801f,0.13604421f,0.92829391f)),
            new Pose(9, new Quaternion(-0.24097299f,0.83930346f,0.47742707f,-0.09780134f), new Quaternion(0.26644540f,0.24762779f,-0.03575763f,0.93081078f), new Quaternion(-0.13842476f,0.32438853f,0.13460915f,0.92600812f)),
            new Pose(10, new Quaternion(-0.23747306f,0.84336485f,0.47237046f,-0.09596054f), new Quaternion(0.26506713f,0.24771745f,-0.03558018f,0.93118716f), new Quaternion(-0.14073034f,0.32896925f,0.13364296f,0.92418275f)),
            new Pose(11, new Quaternion(-0.23293196f,0.84803017f,0.46618307f,-0.09623346f), new Quaternion(0.26563963f,0.24768012f,-0.03565394f,0.93103112f), new Quaternion(-0.14170932f,0.33265106f,0.13212373f,0.92293286f)),
            new Pose(12, new Quaternion(-0.23069971f,0.85159412f,0.46071082f,-0.09649159f), new Quaternion(0.26644616f,0.24761968f,-0.03576007f,0.93081263f), new Quaternion(-0.14264922f,0.33568820f,0.13221258f,0.92167482f)),
            new Pose(13, new Quaternion(-0.23041150f,0.85320700f,0.45775972f,-0.09697631f), new Quaternion(0.26574544f,0.24767448f,-0.03566720f,0.93100191f), new Quaternion(-0.14299553f,0.33854061f,0.13297101f,0.92046795f)),
            new Pose(14, new Quaternion(-0.23022776f,0.85668689f,0.45131178f,-0.09695576f), new Quaternion(0.26491366f,0.24773398f,-0.03555852f,0.93122726f), new Quaternion(-0.14550049f,0.34308899f,0.13098425f,0.91867441f)),
            new Pose(15, new Quaternion(-0.23171090f,0.85847159f,0.44715457f,-0.09689880f), new Quaternion(0.26106795f,0.24800759f,-0.03505573f,0.93225901f), new Quaternion(-0.14807919f,0.34747327f,0.12876867f,0.91692612f)),
            new Pose(16, new Quaternion(-0.23276517f,0.85806721f,0.44711756f,-0.09811686f), new Quaternion(0.25475838f,0.24845221f,-0.03422945f,0.93391542f), new Quaternion(-0.14874369f,0.35047293f,0.12606546f,0.91605215f)),
            new Pose(17, new Quaternion(-0.23212899f,0.85887190f,0.44552053f,-0.09983312f), new Quaternion(0.25027910f,0.24874674f,-0.03364675f,0.93506862f), new Quaternion(-0.14916701f,0.35285675f,0.12400927f,0.91534858f)),
            new Pose(18, new Quaternion(-0.22584082f,0.86423874f,0.43759335f,-0.10295334f), new Quaternion(0.25351519f,0.24853326f,-0.03406809f,0.93423800f), new Quaternion(-0.14892697f,0.35590307f,0.12395177f,0.91421536f)),
            new Pose(19, new Quaternion(-0.21701650f,0.87205984f,0.42556081f,-0.10636479f), new Quaternion(0.26007795f,0.24807531f,-0.03492687f,0.93252250f), new Quaternion(-0.14822435f,0.35882114f,0.12389957f,0.91319539f)),
            new Pose(20, new Quaternion(-0.20806362f,0.88053534f,0.41160543f,-0.10930697f), new Quaternion(0.26832662f,0.24748520f,-0.03600543f,0.93029861f), new Quaternion(-0.14709916f,0.36133363f,0.12386303f,0.91239125f)),
            new Pose(21, new Quaternion(-0.20091632f,0.88838644f,0.39765646f,-0.11077685f), new Quaternion(0.27493981f,0.24699763f,-0.03687020f,0.92846155f), new Quaternion(-0.14597873f,0.36304733f,0.12320346f,0.91198013f)),
            new Pose(22, new Quaternion(-0.19778446f,0.89503517f,0.38432697f,-0.10993698f), new Quaternion(0.28019984f,0.24660448f,-0.03755688f,0.92696481f), new Quaternion(-0.14617974f,0.36439871f,0.12320329f,0.91140881f)),
            new Pose(23, new Quaternion(-0.19774147f,0.89878853f,0.37582340f,-0.10878542f), new Quaternion(0.28334743f,0.24635760f,-0.03797016f,0.92605639f), new Quaternion(-0.14636150f,0.36566758f,0.12322541f,0.91086828f)),
            new Pose(24, new Quaternion(-0.19997344f,0.89938071f,0.37335272f,-0.10831761f), new Quaternion(0.28400287f,0.24630425f,-0.03805672f,0.92586623f), new Quaternion(-0.14640046f,0.36702651f,0.12307270f,0.91033596f)),
            new Pose(25, new Quaternion(-0.20288834f,0.89764179f,0.37582723f,-0.10876319f), new Quaternion(0.28333766f,0.24636601f,-0.03796651f,0.92605729f), new Quaternion(-0.14602861f,0.36817084f,0.12302278f,0.90994026f)),
            new Pose(26, new Quaternion(-0.20422449f,0.89616937f,0.37858696f,-0.10883353f), new Quaternion(0.28093884f,0.24659370f,-0.03763948f,0.92674063f), new Quaternion(-0.14598555f,0.36849805f,0.12241234f,0.90989704f)),
            new Pose(27, new Quaternion(-0.20531339f,0.89402643f,0.38306179f,-0.10875117f), new Quaternion(0.27966486f,0.24688579f,-0.03741331f,0.92705729f), new Quaternion(-0.14703819f,0.36805565f,0.12309857f,0.90981402f)),
            new Pose(28, new Quaternion(-0.19912588f,0.89620696f,0.38196828f,-0.10612349f), new Quaternion(0.27745226f,0.24740967f,-0.03701653f,0.92759823f), new Quaternion(-0.14943916f,0.36541423f,0.12319791f,0.91047386f)),
        };

        // The sweep now starts in the same grip as the standing cut. Preserve
        // a preceding high guard briefly, then follow each key on its own tick.
        internal static Pose PivotGrip(MoveId move, Pose from, int age, int joinAge)
        {
            float weight = Mathf.Clamp01(Quaternion.Angle(from.arm, relaxed.arm) / 58f);
            float fade = Mathf.SmoothStep(1f, 0f, (age + 1f) / (joinAge + 1f));
            Pose key = move == MoveId.KickBack ? kickB[age] : kickD[age];
            return key.Blend(from, weight * fade);
        }

        // Lead and follow are ticks around the existing damaging window.
        // Width is the fraction of steel used for the wake, measured from the tip.
        internal static (int lead, int follow, float width, float life) Stroke(MoveId move, bool reply = false) => move switch
        {
            MoveId.Jab           => (4, 0, .39f, .115f),
            MoveId.Cross         => (5, 0, .48f, .125f),
            MoveId.Finisher      => (7, 1, .62f, .170f),
            MoveId.Heavy         => (6, 0, .65f, .180f),
            MoveId.WeaponForward => (4, 0, .36f, .120f),
            MoveId.WeaponUp when reply => (6, 2, .61f, .175f),
            MoveId.WeaponUp      => (4, 3, .54f, .155f),
            MoveId.WeaponDown    => (6, 0, .56f, .145f),
            MoveId.WeaponBack    => (5, 1, .44f, .135f),
            _                    => (3, 5, .00f, .120f)
        };

        // The stepping opener leaves the chest closer to square. When a
        // short recoil goes straight into a kick, let the forearm roll out
        // across three ticks. Keep the actual upper arm and hand keys.
        internal static Pose RecoilPivot(int age)
        {
            Pose p = Sample(MoveId.Kick, age, 0f, 0f, 0f);
            Quaternion elbow = age switch
            {
                4 => new Quaternion(0.25249262f,0.09466524f,-0.07575891f,0.95997216f),
                5 => new Quaternion(0.30162883f,0.06888569f,-0.10294004f,0.94534552f),
                6 => new Quaternion(0.32392343f,-0.04014201f,-0.15210709f,0.93291246f),
                _ => p.elbow
            };
            return new Pose(age, p.arm, elbow, p.wrist);
        }

        internal static Pose Sample(MoveId move, int age, float brace, float rest, float elbowFollow, bool stepCut = false)
        {
            if (move == MoveId.None) return Stance(brace, rest, elbowFollow);
            if (move == MoveId.DashBack && (uint)age < rearStep.Length) return rearStep[age];
            if (move == MoveId.DashForward && (uint)age < frontStep.Length) return frontStep[age];
            Pose[] arc = move switch
            {
                MoveId.Jab => stepCut ? stepJab : jab,
                MoveId.Heavy => heavy,
                MoveId.WeaponUp => up,
                MoveId.WeaponDown => down,
                MoveId.WeaponForward => forward,
                MoveId.WeaponBack => back,
                MoveId.Cross => cross,
                MoveId.Finisher => finish,
                MoveId.Kick => kick,
                MoveId.KickForward => kickF,
                MoveId.KickUp => kickU,
                MoveId.KickDown => kickD,
                MoveId.KickBack => kickB,
                _ => ready
            };
            if (arc.Length==1) return arc[0];
            int last=arc.Length-1;
            if (age>=arc[last].age) return arc[last].Blend(ready[0],(age-arc[last].age)/8f);
            int i=0;
            while (i+1<last && age>arc[i+1].age) ++i;
            Pose a=arc[i], b=arc[i+1];
            return a.Blend(b,(age-a.age)/(float)(b.age-a.age));
        }
    }
}
