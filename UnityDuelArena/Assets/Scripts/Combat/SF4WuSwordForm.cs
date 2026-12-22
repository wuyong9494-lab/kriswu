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

        static readonly Pose[] ready =
        {
            new Pose(0, new Quaternion(-0.141959f,0.865781f,0.479018f,0.028504f), new Quaternion(0.429494f,0.233293f,-0.055274f,0.870663f), new Quaternion(-0.103433f,0.524357f,0.192086f,0.823076f)),
        };
        // The attack tracks end at ready. Only the grounded stance lets the
        // elbow hang below the pauldron, then fold under the hilt on the catch.
        static readonly Pose relaxed = new Pose(0, new Quaternion(-0.1704799f,0.8785105f,0.4462587f,0.0030064f),
            new Quaternion(0.3938928f,0.2304852f,-0.0538551f,0.8881580f),
            new Quaternion(-0.1410238f,0.5239315f,0.1887484f,0.8185244f));
        static readonly Pose guard = new Pose(0, new Quaternion(-0.3135614f,0.8633647f,0.0816084f,-0.3868084f),
            new Quaternion(0.5192841f,0.0706025f,-0.1637774f,0.8357849f),
            new Quaternion(-0.1855607f,0.2073302f,0.0543035f,0.9589747f));
        static readonly Pose[] jab =
        {
            new Pose(0, new Quaternion(-0.00507f,-0.462874f,0.180129f,0.867914f), new Quaternion(0.321042f,-0.11435f,-0.18089f,0.92257f), new Quaternion(-0.202025f,-0.187779f,0.039909f,0.960381f)),
            new Pose(1, new Quaternion(0.142285f,0.772354f,0.000381f,-0.619051f), new Quaternion(0.451938f,0.028763f,-0.168539f,0.875511f), new Quaternion(-0.176219f,-0.031261f,0.046382f,0.982761f)),
            new Pose(2, new Quaternion(0.073019f,0.885484f,0.104406f,-0.446863f), new Quaternion(0.508301f,0.130218f,-0.122468f,0.842422f), new Quaternion(-0.162741f,0.09853f,0.0751f,0.97886f)),
            new Pose(3, new Quaternion(-0.068151f,0.893827f,0.128912f,-0.42404f), new Quaternion(0.477794f,0.161856f,-0.098495f,0.857796f), new Quaternion(-0.168571f,0.200651f,0.125712f,0.956828f)),
            new Pose(4, new Quaternion(-0.176627f,0.895361f,0.180743f,-0.366693f), new Quaternion(0.440994f,0.186394f,-0.080128f,0.874278f), new Quaternion(-0.148167f,0.310698f,0.157596f,0.925569f)),
            new Pose(5, new Quaternion(-0.25349f,0.89297f,0.23983f,-0.284303f), new Quaternion(0.402979f,0.205917f,-0.065963f,0.8893f), new Quaternion(-0.126464f,0.410246f,0.173414f,0.886359f)),
            new Pose(6, new Quaternion(-0.306496f,0.883307f,0.303785f,-0.183148f), new Quaternion(0.358036f,0.227114f,-0.051807f,0.904182f), new Quaternion(-0.109341f,0.492992f,0.183158f,0.843479f)),
            new Pose(7, new Quaternion(-0.334691f,0.868672f,0.353471f,-0.091923f), new Quaternion(0.302918f,0.243042f,-0.040122f,0.920631f), new Quaternion(-0.10703f,0.544819f,0.195507f,0.80839f)),
            new Pose(8, new Quaternion(-0.338954f,0.853539f,0.394937f,-0.024605f), new Quaternion(0.246867f,0.255611f,-0.030449f,0.934234f), new Quaternion(-0.119288f,0.564581f,0.214774f,0.787966f)),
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
        static readonly Pose[] heavy =
        {
            new Pose(0, new Quaternion(0.006209f,-0.423901f,0.24687f,0.871392f), new Quaternion(0.33511f,-0.154905f,-0.209745f,0.90538f), new Quaternion(-0.214003f,-0.269244f,0.055369f,0.93736f)),
            new Pose(1, new Quaternion(-0.131377f,-0.615946f,0.039635f,0.775744f), new Quaternion(0.459772f,-0.028792f,-0.207055f,0.863081f), new Quaternion(-0.17344f,-0.134853f,0.095251f,0.970907f)),
            new Pose(2, new Quaternion(0.158969f,0.796221f,0.087998f,-0.577076f), new Quaternion(0.583617f,0.077853f,-0.17508f,0.789099f), new Quaternion(-0.190111f,0.003336f,0.103767f,0.976258f)),
            new Pose(3, new Quaternion(0.105645f,0.847819f,0.224781f,-0.468525f), new Quaternion(0.664203f,0.145742f,-0.128144f,0.721922f), new Quaternion(-0.174791f,0.130018f,0.129271f,0.967384f)),
            new Pose(4, new Quaternion(0.022644f,0.86839f,0.236768f,-0.435118f), new Quaternion(0.657807f,0.164147f,-0.1113f,0.726607f), new Quaternion(-0.158231f,0.238548f,0.151346f,0.946125f)),
            new Pose(5, new Quaternion(-0.058344f,0.878976f,0.258695f,-0.396325f), new Quaternion(0.657378f,0.170768f,-0.105334f,0.726359f), new Quaternion(-0.141533f,0.346532f,0.163824f,0.912714f)),
            new Pose(6, new Quaternion(-0.138606f,0.86269f,0.338488f,-0.349255f), new Quaternion(0.687927f,0.180412f,-0.094406f,0.696631f), new Quaternion(-0.12605f,0.451986f,0.170322f,0.866493f)),
            new Pose(7, new Quaternion(-0.212076f,0.852871f,0.359537f,-0.313637f), new Quaternion(0.708296f,0.181175f,-0.091154f,0.676153f), new Quaternion(-0.124282f,0.515192f,0.161449f,0.832505f)),
            new Pose(8, new Quaternion(-0.262399f,0.865569f,0.318893f,-0.283275f), new Quaternion(0.710355f,0.180625f,-0.091419f,0.674101f), new Quaternion(-0.134385f,0.527131f,0.139404f,0.82743f)),
            new Pose(9, new Quaternion(-0.290931f,0.876584f,0.277151f,-0.264854f), new Quaternion(0.71061f,0.180557f,-0.091452f,0.673846f), new Quaternion(-0.144253f,0.527874f,0.118193f,0.828596f)),
            new Pose(12, new Quaternion(-0.310884f,0.880982f,0.221947f,-0.279215f), new Quaternion(0.713456f,0.179791f,-0.091818f,0.670988f), new Quaternion(-0.172676f,0.5273f,0.08402f,0.827695f)),
            // Aim the cutting edge through the opponent's depth plane at age
            // 22. Blend the shoulder, elbow and wrist back by age 30.
            new Pose(15, new Quaternion(-0.300322f,0.87461f,0.239907f,-0.295479f), new Quaternion(0.702552f,0.182691f,-0.090415f,0.681814f), new Quaternion(-0.181079f,0.527046f,0.070803f,0.827297f)),
            new Pose(16, new Quaternion(-0.289568f,0.873072f,0.261605f,-0.292331f), new Quaternion(0.689811f,0.186099f,-0.088865f,0.693997f), new Quaternion(-0.17677f,0.527942f,0.076306f,0.827168f)),
            new Pose(17, new Quaternion(-0.271045f,0.870784f,0.296509f,-0.283465f), new Quaternion(0.669197f,0.191491f,-0.086453f,0.712764f), new Quaternion(-0.166704f,0.530147f,0.08892f,0.826588f)),
            new Pose(18, new Quaternion(-0.239093f,0.87003f,0.342219f,-0.262238f), new Quaternion(0.640541f,0.198506f,-0.083117f,0.737153f), new Quaternion(-0.150805f,0.532991f,0.109742f,0.825309f)),
            new Pose(19, new Quaternion(-0.194302f,0.86966f,0.394065f,-0.225056f), new Quaternion(0.605488f,0.206346f,-0.079025f,0.764566f), new Quaternion(-0.131083f,0.535674f,0.136539f,0.822939f)),
            new Pose(20, new Quaternion(-0.141707f,0.867175f,0.444278f,-0.174765f), new Quaternion(0.569725f,0.213601f,-0.074841f,0.790055f), new Quaternion(-0.111824f,0.53761f,0.16328f,0.81964f)),
            new Pose(21, new Quaternion(-0.095738f,0.860815f,0.485524f,-0.11874f), new Quaternion(0.543011f,0.218594f,-0.071728f,0.807596f), new Quaternion(-0.097935f,0.538713f,0.182722f,0.816584f)),
            new Pose(22, new Quaternion(-0.068101f,0.853198f,0.513717f,-0.059246f), new Quaternion(0.532139f,0.220523f,-0.070459f,0.814391f), new Quaternion(-0.091611f,0.538969f,0.191813f,0.815063f)),
            new Pose(23, new Quaternion(-0.055016f,0.846723f,0.52914f,0.006708f), new Quaternion(0.538029f,0.219456f,-0.071122f,0.810744f), new Quaternion(-0.090282f,0.538151f,0.194754f,0.815055f)),
            new Pose(24, new Quaternion(-0.05366f,0.841262f,0.53194f,0.080241f), new Quaternion(0.552642f,0.216723f,-0.072759f,0.801451f), new Quaternion(-0.091301f,0.536464f,0.195249f,0.815934f)),
            new Pose(25, new Quaternion(-0.0577f,0.836156f,0.523395f,0.153534f), new Quaternion(0.568321f,0.213591f,-0.074449f,0.791105f), new Quaternion(-0.093418f,0.53415f,0.194886f,0.817299f)),
            new Pose(26, new Quaternion(-0.063025f,0.831615f,0.50801f,0.215338f), new Quaternion(0.578313f,0.211349f,-0.075381f,0.784349f), new Quaternion(-0.095839f,0.531494f,0.194509f,0.818838f)),
            new Pose(27, new Quaternion(-0.073586f,0.82935f,0.490536f,0.257175f), new Quaternion(0.577946f,0.211015f,-0.074991f,0.784747f), new Quaternion(-0.097505f,0.528754f,0.195342f,0.820216f)),
            new Pose(28, new Quaternion(-0.086437f,0.831333f,0.47181f,0.28073f), new Quaternion(0.564923f,0.21306f,-0.073014f,0.793811f), new Quaternion(-0.098657f,0.526327f,0.196549f,0.82135f)),
            new Pose(29, new Quaternion(-0.099168f,0.835616f,0.453822f,0.293184f), new Quaternion(0.539652f,0.217241f,-0.06954f,0.810399f), new Quaternion(-0.099514f,0.524613f,0.197339f,0.822153f)),
            new Pose(30, new Quaternion(-0.111033f,0.841835f,0.436505f,0.297404f), new Quaternion(0.502139f,0.223198f,-0.064623f,0.832985f), new Quaternion(-0.100087f,0.52399f,0.197256f,0.8225f)),
            new Pose(33, new Quaternion(-0.138502f,0.855416f,0.393072f,0.30753f), new Quaternion(0.369328f,0.240206f,-0.047531f,0.896459f), new Quaternion(-0.101778f,0.524178f,0.194645f,0.822795f)),
            new Pose(36, new Quaternion(-0.152687f,0.857332f,0.368494f,0.325394f), new Quaternion(0.273292f,0.2488f,-0.035171f,0.928533f), new Quaternion(-0.102209f,0.524225f,0.193978f,0.822869f)),
            new Pose(39, new Quaternion(-0.156796f,0.868118f,0.340976f,0.324841f), new Quaternion(0.233096f,0.250401f,-0.030293f,0.939174f), new Quaternion(-0.102905f,0.524301f,0.192902f,0.822987f)),
            new Pose(42, new Quaternion(-0.159018f,0.87597f,0.332458f,0.311227f), new Quaternion(0.231314f,0.244851f,-0.031476f,0.941037f), new Quaternion(-0.103124f,0.524324f,0.192564f,0.823024f)),
            new Pose(45, new Quaternion(-0.160736f,0.87472f,0.338552f,0.307264f), new Quaternion(0.231487f,0.250134f,-0.030176f,0.939647f), new Quaternion(-0.103318f,0.524345f,0.192263f,0.823057f)),
            new Pose(48, new Quaternion(-0.16319f,0.877374f,0.341355f,0.29506f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.105801f,0.524604f,0.188425f,0.823464f)),
            new Pose(51, new Quaternion(-0.167833f,0.884199f,0.338829f,0.274262f), new Quaternion(0.231517f,0.251067f,-0.029946f,0.939398f), new Quaternion(-0.110728f,0.525085f,0.180796f,0.824219f)),
            new Pose(54, new Quaternion(-0.174372f,0.89269f,0.336972f,0.243204f), new Quaternion(0.231362f,0.246298f,-0.03112f,0.94066f), new Quaternion(-0.116354f,0.52558f,0.172076f,0.824995f)),
            new Pose(57, new Quaternion(-0.182253f,0.901178f,0.336979f,0.202751f), new Quaternion(0.231128f,0.239422f,-0.032809f,0.942433f), new Quaternion(-0.122268f,0.526037f,0.162894f,0.825713f)),
            new Pose(60, new Quaternion(-0.191989f,0.907898f,0.338747f,0.155283f), new Quaternion(0.230925f,0.233706f,-0.034209f,0.943867f), new Quaternion(-0.127536f,0.526389f,0.154703f,0.826266f)),
            new Pose(63, new Quaternion(-0.204019f,0.91048f,0.343495f,0.106837f), new Quaternion(0.230945f,0.234239f,-0.034078f,0.943735f), new Quaternion(-0.130252f,0.526551f,0.150476f,0.82652f)),
            new Pose(65, new Quaternion(-0.212044f,0.909929f,0.347457f,0.079628f), new Quaternion(0.231106f,0.238777f,-0.032967f,0.942597f), new Quaternion(-0.13052f,0.526566f,0.150058f,0.826544f)),
        };
        static readonly Pose[] up =
        {
            new Pose(0, new Quaternion(-0.119202f,0.903971f,0.385161f,-0.142406f), new Quaternion(0.361192f,0.151839f,-0.082887f,0.916305f), new Quaternion(-0.122486f,0.446827f,0.17822f,0.86809f)),
            new Pose(1, new Quaternion(-0.070493f,0.918323f,0.336751f,-0.195735f), new Quaternion(0.379482f,0.153744f,-0.085702f,0.908301f), new Quaternion(-0.122425f,0.452013f,0.177076f,0.865645f)),
            new Pose(2, new Quaternion(-0.005586f,0.918957f,0.306811f,-0.247699f), new Quaternion(0.416756f,0.155205f,-0.092021f,0.890931f), new Quaternion(-0.121248f,0.458455f,0.177715f,0.862285f)),
            new Pose(3, new Quaternion(0.018684f,0.917115f,0.308904f,-0.251256f), new Quaternion(0.452487f,0.177064f,-0.086529f,0.869722f), new Quaternion(-0.113424f,0.48341f,0.185588f,0.847943f)),
            new Pose(6, new Quaternion(0.038196f,0.917912f,0.309446f,-0.245401f), new Quaternion(0.55429f,0.214629f,-0.071335f,0.801005f), new Quaternion(-0.09503f,0.523397f,0.205063f,0.821568f)),
            // Keep the edge at torso height through the first active tick.
            // The upward follow-through starts after contact. Shared by the
            // directional cut and the same move used as a Court response.
            new Pose(7, new Quaternion(0.040849f,0.919632f,0.283811f,-0.268439f), new Quaternion(0.598645f,0.206357f,-0.077043f,0.770133f), new Quaternion(-0.090578f,0.522835f,0.211927f,0.820686f)),
            new Pose(8, new Quaternion(0.00842f,0.927898f,0.231672f,-0.291996f), new Quaternion(0.604222f,0.197098f,-0.084164f,0.767453f), new Quaternion(-0.093496f,0.511282f,0.220029f,0.825492f)),
            new Pose(9, new Quaternion(-0.043459f,0.937428f,0.133642f,-0.31856f), new Quaternion(0.555456f,0.193905f,-0.08574f,0.804063f), new Quaternion(-0.100167f,0.496046f,0.224124f,0.83287f)),
            new Pose(10, new Quaternion(-0.087101f,0.935916f,-0.002668f,-0.341274f), new Quaternion(0.441558f,0.189331f,-0.078635f,0.873497f), new Quaternion(-0.106826f,0.474598f,0.221722f,0.845094f)),
            new Pose(11, new Quaternion(-0.079836f,0.922572f,-0.122401f,-0.35708f), new Quaternion(0.331057f,0.158791f,-0.074093f,0.927198f), new Quaternion(-0.114611f,0.440672f,0.211751f,0.864774f)),
            new Pose(12, new Quaternion(-0.043547f,0.926166f,-0.136255f,-0.348934f), new Quaternion(0.302501f,0.126851f,-0.079127f,0.941351f), new Quaternion(-0.127403f,0.412157f,0.202878f,0.879054f)),
            new Pose(13, new Quaternion(-0.007944f,0.940325f,-0.098601f,-0.325581f), new Quaternion(0.317704f,0.107776f,-0.089765f,0.937758f), new Quaternion(-0.146708f,0.394389f,0.197926f,0.885302f)),
            new Pose(14, new Quaternion(-0.0096f,0.956264f,-0.064314f,-0.285184f), new Quaternion(0.304057f,0.10349f,-0.08759f,0.942957f), new Quaternion(-0.160614f,0.385586f,0.192813f,0.88789f)),
            new Pose(15, new Quaternion(-0.006106f,0.965023f,-0.038368f,-0.259272f), new Quaternion(0.290613f,0.097958f,-0.085717f,0.947946f), new Quaternion(-0.173538f,0.374607f,0.187063f,0.891382f)),
            new Pose(16, new Quaternion(0.003255f,0.968478f,-0.014998f,-0.248625f), new Quaternion(0.293718f,0.096669f,-0.08703f,0.947001f), new Quaternion(-0.175878f,0.375355f,0.180401f,0.891982f)),
            new Pose(17, new Quaternion(-0.043661f,0.977054f,-0.012704f,-0.20808f), new Quaternion(0.247534f,0.110252f,-0.069962f,0.96004f), new Quaternion(-0.178446f,0.388185f,0.182098f,0.885613f)),
            new Pose(18, new Quaternion(-0.108996f,0.978144f,-0.01318f,-0.17658f), new Quaternion(0.213915f,0.129577f,-0.056112f,0.966593f), new Quaternion(-0.165285f,0.405501f,0.18688f,0.87939f)),
            new Pose(19, new Quaternion(-0.168732f,0.974666f,0.101668f,-0.10592f), new Quaternion(0.352645f,0.15196f,-0.081103f,0.919767f), new Quaternion(-0.15746f,0.433533f,0.195973f,0.865362f)),
            new Pose(20, new Quaternion(-0.221879f,0.950242f,0.214957f,-0.040045f), new Quaternion(0.49111f,0.165979f,-0.097938f,0.849511f), new Quaternion(-0.144255f,0.460975f,0.201708f,0.85206f)),
            new Pose(21, new Quaternion(-0.270456f,0.909471f,0.314945f,0.022933f), new Quaternion(0.593463f,0.171643f,-0.103734f,0.779474f), new Quaternion(-0.116591f,0.485845f,0.197717f,0.843367f)),
            new Pose(22, new Quaternion(-0.326641f,0.845141f,0.419349f,0.056466f), new Quaternion(0.643766f,0.17069f,-0.105622f,0.738427f), new Quaternion(-0.094392f,0.503821f,0.200624f,0.834868f)),
            new Pose(23, new Quaternion(-0.382279f,0.768774f,0.509325f,0.058628f), new Quaternion(0.660833f,0.167691f,-0.108034f,0.723538f), new Quaternion(-0.088601f,0.516582f,0.202273f,0.827272f)),
            new Pose(24, new Quaternion(-0.427972f,0.717274f,0.547956f,0.045846f), new Quaternion(0.658731f,0.16381f,-0.111598f,0.7258f), new Quaternion(-0.090478f,0.523389f,0.203414f,0.822496f)),
            new Pose(27, new Quaternion(-0.455009f,0.707987f,0.53989f,-0.015493f), new Quaternion(0.536109f,0.158961f,-0.107984f,0.821984f), new Quaternion(-0.122336f,0.509663f,0.165472f,0.835402f)),
            new Pose(30, new Quaternion(-0.476025f,0.737516f,0.476881f,-0.045327f), new Quaternion(0.423844f,0.161551f,-0.090145f,0.886641f), new Quaternion(-0.1513f,0.461978f,0.121661f,0.86538f)),
            new Pose(33, new Quaternion(-0.477494f,0.785988f,0.377468f,-0.108349f), new Quaternion(0.337684f,0.148495f,-0.07935f,0.926079f), new Quaternion(-0.173096f,0.378102f,0.080656f,0.905854f)),
            new Pose(36, new Quaternion(-0.479927f,0.802619f,0.324263f,-0.142572f), new Quaternion(0.278893f,0.147596f,-0.066805f,0.946558f), new Quaternion(-0.182958f,0.330282f,0.05503f,0.924344f)),
            new Pose(39, new Quaternion(-0.440841f,0.823869f,0.329635f,-0.135056f), new Quaternion(0.262513f,0.156676f,-0.060463f,0.950202f), new Quaternion(-0.187206f,0.337298f,0.043614f,0.921565f)),
            new Pose(42, new Quaternion(-0.381182f,0.838946f,0.373118f,-0.107943f), new Quaternion(0.283144f,0.15994f,-0.063872f,0.943488f), new Quaternion(-0.180898f,0.388215f,0.062336f,0.901487f)),
            new Pose(45, new Quaternion(-0.311872f,0.846899f,0.425823f,-0.064595f), new Quaternion(0.306334f,0.164925f,-0.066967f,0.935133f), new Quaternion(-0.16619f,0.457657f,0.093914f,0.868396f)),
            new Pose(48, new Quaternion(-0.242715f,0.858513f,0.451414f,-0.016437f), new Quaternion(0.299788f,0.181158f,-0.060256f,0.934708f), new Quaternion(-0.148884f,0.512732f,0.122184f,0.836666f)),
            new Pose(50, new Quaternion(-0.206072f,0.865852f,0.455841f,0.006537f), new Quaternion(0.28348f,0.200019f,-0.051399f,0.936477f), new Quaternion(-0.137012f,0.526895f,0.139942f,0.827059f)),
        };
        static readonly Pose[] down =
        {
            new Pose(0, new Quaternion(-0.217485f,0.696119f,0.051858f,-0.682224f), new Quaternion(0.212494f,-0.036081f,-0.096659f,0.9717f), new Quaternion(-0.188457f,0.017384f,0.11215f,0.975502f)),
            new Pose(1, new Quaternion(-0.098928f,0.793597f,0.062047f,-0.597133f), new Quaternion(0.244875f,0.04298f,-0.088074f,0.964589f), new Quaternion(-0.179176f,0.132932f,0.096681f,0.969989f)),
            new Pose(2, new Quaternion(-0.025385f,0.866487f,0.125357f,-0.482537f), new Quaternion(0.30431f,0.133377f,-0.077328f,0.940014f), new Quaternion(-0.16301f,0.252801f,0.102088f,0.948208f)),
            new Pose(3, new Quaternion(-0.054238f,0.908324f,0.168017f,-0.379177f), new Quaternion(0.3196f,0.205756f,-0.055035f,0.923305f), new Quaternion(-0.152f,0.365564f,0.124354f,0.909832f)),
            new Pose(4, new Quaternion(-0.105318f,0.919118f,0.168404f,-0.340251f), new Quaternion(0.303268f,0.235787f,-0.042582f,0.92229f), new Quaternion(-0.138655f,0.444909f,0.147773f,0.87235f)),
            new Pose(6, new Quaternion(-0.15754f,0.923552f,0.13843f,-0.321044f), new Quaternion(0.264655f,0.249435f,-0.03406f,0.930903f), new Quaternion(-0.112695f,0.522448f,0.178299f,0.82617f)),
            new Pose(8, new Quaternion(-0.164966f,0.918169f,0.110289f,-0.342911f), new Quaternion(0.247619f,0.250623f,-0.031867f,0.935338f), new Quaternion(-0.102712f,0.52428f,0.1932f,0.822955f)),
            new Pose(9, new Quaternion(-0.156896f,0.920193f,0.107516f,-0.342154f), new Quaternion(0.256964f,0.249982f,-0.03307f,0.932944f), new Quaternion(-0.09968f,0.523944f,0.197885f,0.822428f)),
            new Pose(10, new Quaternion(-0.142566f,0.933853f,0.100667f,-0.312185f), new Quaternion(0.274271f,0.248726f,-0.035297f,0.928259f), new Quaternion(-0.096018f,0.52359f,0.202884f,0.821871f)),
            new Pose(11, new Quaternion(-0.135557f,0.960262f,0.088739f,-0.227257f), new Quaternion(0.280839f,0.248227f,-0.036143f,0.926394f), new Quaternion(-0.090311f,0.523159f,0.209252f,0.821196f)),
            new Pose(12, new Quaternion(-0.140569f,0.981253f,0.103749f,-0.081361f), new Quaternion(0.259318f,0.249816f,-0.033373f,0.932326f), new Quaternion(-0.08509f,0.522092f,0.220376f,0.81952f)),
            new Pose(13, new Quaternion(-0.136372f,0.965641f,0.205956f,0.080765f), new Quaternion(0.23139f,0.24714f,-0.030913f,0.940439f), new Quaternion(-0.079049f,0.512677f,0.232448f,0.822728f)),
            new Pose(14, new Quaternion(-0.122852f,0.924911f,0.338221f,0.122696f), new Quaternion(0.235917f,0.18239f,-0.048007f,0.953295f), new Quaternion(-0.097308f,0.445535f,0.225415f,0.86094f)),
            new Pose(15, new Quaternion(-0.116776f,0.877714f,0.441117f,0.146276f), new Quaternion(0.227466f,0.157764f,-0.052498f,0.959486f), new Quaternion(-0.106252f,0.410723f,0.22134f,0.878081f)),
            new Pose(16, new Quaternion(-0.109554f,0.811112f,0.546585f,0.177031f), new Quaternion(0.226438f,0.139686f,-0.056768f,0.962284f), new Quaternion(-0.112974f,0.383666f,0.217986f,0.890236f)),
            new Pose(17, new Quaternion(-0.105349f,0.773903f,0.596215f,0.185751f), new Quaternion(0.238387f,0.131886f,-0.061707f,0.960193f), new Quaternion(-0.116014f,0.371166f,0.216383f,0.895519f)),
            new Pose(18, new Quaternion(-0.112247f,0.761143f,0.610419f,0.188281f), new Quaternion(0.236714f,0.1282f,-0.062257f,0.96107f), new Quaternion(-0.116804f,0.367893f,0.215958f,0.896869f)),
            new Pose(19, new Quaternion(-0.119039f,0.767625f,0.605046f,0.174645f), new Quaternion(0.225108f,0.118072f,-0.061831f,0.965175f), new Quaternion(-0.117612f,0.36453f,0.215519f,0.898241f)),
            new Pose(20, new Quaternion(-0.15041f,0.78307f,0.573232f,0.188635f), new Quaternion(0.253927f,0.136473f,-0.064272f,0.955387f), new Quaternion(-0.110313f,0.394471f,0.219345f,0.885501f)),
            new Pose(21, new Quaternion(-0.180418f,0.7848f,0.551739f,0.217076f), new Quaternion(0.36496f,0.167961f,-0.073455f,0.912796f), new Quaternion(-0.09745f,0.445785f,0.225002f,0.860903f)),
            new Pose(22, new Quaternion(-0.206889f,0.772483f,0.541764f,0.258764f), new Quaternion(0.483271f,0.196129f,-0.075733f,0.849851f), new Quaternion(-0.086876f,0.49397f,0.226727f,0.83489f)),
            new Pose(23, new Quaternion(-0.216074f,0.758989f,0.547036f,0.279283f), new Quaternion(0.526571f,0.20982f,-0.072404f,0.820644f), new Quaternion(-0.087737f,0.514974f,0.218676f,0.824187f)),
            new Pose(24, new Quaternion(-0.213795f,0.762885f,0.550567f,0.26301f), new Quaternion(0.495705f,0.210383f,-0.071836f,0.839557f), new Quaternion(-0.095358f,0.507981f,0.208745f,0.830233f)),
            new Pose(25, new Quaternion(-0.215679f,0.791035f,0.528553f,0.21995f), new Quaternion(0.415828f,0.198122f,-0.071163f,0.884743f), new Quaternion(-0.105518f,0.477123f,0.200715f,0.849078f)),
            new Pose(26, new Quaternion(-0.224419f,0.827427f,0.48626f,0.168973f), new Quaternion(0.330236f,0.178491f,-0.06662f,0.924471f), new Quaternion(-0.117408f,0.434997f,0.191077f,0.872056f)),
            new Pose(27, new Quaternion(-0.233672f,0.858127f,0.441062f,0.120333f), new Quaternion(0.26639f,0.159005f,-0.060616f,0.948725f), new Quaternion(-0.129097f,0.392656f,0.179402f,0.892732f)),
            new Pose(30, new Quaternion(-0.242292f,0.889002f,0.387124f,0.033226f), new Quaternion(0.226139f,0.134664f,-0.057948f,0.963f), new Quaternion(-0.151847f,0.325114f,0.142503f,0.922462f)),
            new Pose(33, new Quaternion(-0.245053f,0.866561f,0.428351f,0.074403f), new Quaternion(0.231032f,0.154076f,-0.054219f,0.959138f), new Quaternion(-0.161547f,0.369528f,0.109125f,0.908539f)),
            new Pose(36, new Quaternion(-0.248133f,0.795783f,0.535317f,0.136364f), new Quaternion(0.290263f,0.177743f,-0.059625f,0.938403f), new Quaternion(-0.168624f,0.456626f,0.0893f,0.868956f)),
            new Pose(39, new Quaternion(-0.28138f,0.727927f,0.608745f,0.142746f), new Quaternion(0.324103f,0.182143f,-0.064213f,0.926098f), new Quaternion(-0.163328f,0.507581f,0.098651f,0.84021f)),
            new Pose(42, new Quaternion(-0.320978f,0.707967f,0.621301f,0.098693f), new Quaternion(0.326632f,0.174188f,-0.067557f,0.926502f), new Quaternion(-0.153696f,0.514323f,0.114301f,0.835934f)),
            new Pose(45, new Quaternion(-0.322319f,0.701895f,0.630052f,0.080553f), new Quaternion(0.349918f,0.197554f,-0.062528f,0.913575f), new Quaternion(-0.135759f,0.522768f,0.14232f,0.829474f)),
            new Pose(48, new Quaternion(-0.294767f,0.707462f,0.638149f,0.073321f), new Quaternion(0.386138f,0.237055f,-0.050283f,0.890041f), new Quaternion(-0.111903f,0.525194f,0.178977f,0.824389f)),
            new Pose(51, new Quaternion(-0.261155f,0.746797f,0.611152f,0.024191f), new Quaternion(0.406448f,0.236088f,-0.052308f,0.881094f), new Quaternion(-0.100431f,0.524029f,0.196725f,0.822561f)),
            new Pose(52, new Quaternion(-0.246679f,0.76583f,0.593841f,0.002425f), new Quaternion(0.410461f,0.235615f,-0.052824f,0.879327f), new Quaternion(-0.100067f,0.523988f,0.197287f,0.822497f)),
        };
        static readonly Pose[] forward =
        {
            // One lift, followed by a continuous cut into the original contact pair.
            new Pose(0, new Quaternion(-0.15072753f,0.89341771f,0.41464532f,-0.08458881f), new Quaternion(0.42690185f,0.22769678f,-0.05772279f,0.87325659f), new Quaternion(-0.15950847f,0.43495746f,0.17953026f,0.86783520f)),
            new Pose(1, new Quaternion(-0.11048024f,0.89904639f,0.34596952f,-0.24457065f), new Quaternion(0.48666021f,0.22171529f,-0.06469745f,0.84250721f), new Quaternion(-0.18914004f,0.25805026f,0.15736944f,0.93427564f)),
            new Pose(2, new Quaternion(0.08725896f,-0.89014916f,-0.30425496f,0.32779454f), new Quaternion(0.51792746f,0.21807002f,-0.06833173f,0.82433451f), new Quaternion(-0.20225052f,0.15839395f,0.14295821f,0.95580805f)),
            new Pose(3, new Quaternion(0.04691426f,-0.85574311f,-0.27058099f,0.43850737f), new Quaternion(0.58660798f,0.21287310f,-0.07235450f,0.77803660f), new Quaternion(-0.21730222f,0.02603036f,0.10562900f,0.97002303f)),
            new Pose(4, new Quaternion(0.00583242f,-0.81116437f,-0.23476920f,0.53559478f), new Quaternion(0.64839856f,0.20267643f,-0.07744550f,0.72972855f), new Quaternion(-0.20581526f,-0.08584660f,0.07490052f,0.97193639f)),
            new Pose(5, new Quaternion(-0.00947833f,-0.77441895f,-0.19317046f,0.60238744f), new Quaternion(0.68490614f,0.19503053f,-0.08057480f,0.69740545f), new Quaternion(-0.18382424f,-0.15704955f,0.06436481f,0.96819485f)),
            new Pose(6, new Quaternion(-0.00258739f,0.75690617f,0.14377272f,-0.63750746f), new Quaternion(0.68430027f,0.19522400f,-0.08046709f,0.69795829f), new Quaternion(-0.16143417f,-0.20515291f,0.07534728f,0.96237938f)),
            new Pose(7, new Quaternion(-0.01971690f,0.75350342f,0.10216531f,-0.64915799f), new Quaternion(0.66297307f,0.19731861f,-0.08092250f,0.71762360f), new Quaternion(-0.14275570f,-0.24290936f,0.10845063f,0.95333851f)),
            new Pose(8, new Quaternion(-0.02009242f,0.75386224f,0.08079556f,-0.65173622f), new Quaternion(0.64653666f,0.18852318f,-0.09006282f,0.73371523f), new Quaternion(-0.13337428f,-0.27010103f,0.15341384f,0.94112748f)),
            new Pose(9, new Quaternion(-0.00934353f,0.74936740f,0.06978257f,-0.65840078f), new Quaternion(0.63251248f,0.16500330f,-0.11044065f,0.74866864f), new Quaternion(-0.13682203f,-0.29127523f,0.18870821f,0.92780800f)),
            new Pose(10, new Quaternion(0.00650269f,0.73129209f,0.05753513f,-0.67960231f), new Quaternion(0.62398964f,0.12525380f,-0.14359415f,0.75784506f), new Quaternion(-0.15953670f,-0.31020083f,0.18954585f,0.91782125f)),
            new Pose(11, new Quaternion(0.02570304f,0.70142752f,0.04567241f,-0.71081138f), new Quaternion(0.62353555f,0.07126248f,-0.18993842f,0.75501555f), new Quaternion(-0.18297732f,-0.33406933f,0.16774540f,0.90927359f)),
            new Pose(12, new Quaternion(0.04480927f,0.66939625f,0.02847570f,-0.74100603f), new Quaternion(0.62840691f,0.01129279f,-0.24698177f,0.73754812f), new Quaternion(-0.20489681f,-0.36224526f,0.13190983f,0.89966409f)),
            new Pose(13, new Quaternion(0.061436f,0.644436f,-0.001659f,-0.762184f), new Quaternion(0.626683f,-0.043429f,-0.302967f,0.716654f), new Quaternion(-0.218981f,-0.390425f,0.084491f,0.890212f)),
            new Pose(14, new Quaternion(0.074607f,0.625294f,-0.047716f,-0.775348f), new Quaternion(0.610301f,-0.080736f,-0.335416f,0.7131f), new Quaternion(-0.230276f,-0.406557f,0.03917f,0.883261f)),
            new Pose(15, new Quaternion(0.070169f,0.602945f,-0.086377f,-0.789983f), new Quaternion(0.590434f,-0.118926f,-0.366883f,0.708972f), new Quaternion(-0.23334f,-0.417943f,-0.009943f,0.877939f)),
            new Pose(16, new Quaternion(-0.06186f,-0.573734f,0.11702f,0.808275f), new Quaternion(0.559757f,-0.153798f,-0.383551f,0.718267f), new Quaternion(-0.229531f,-0.418032f,-0.049568f,0.877558f)),
            new Pose(17, new Quaternion(-0.041532f,-0.553366f,0.117893f,0.823506f), new Quaternion(0.524219f,-0.172538f,-0.371837f,0.746433f), new Quaternion(-0.225501f,-0.386511f,-0.071954f,0.891393f)),
            new Pose(18, new Quaternion(-0.005393f,-0.580014f,0.093816f,0.809168f), new Quaternion(0.500301f,-0.142708f,-0.319302f,0.792073f), new Quaternion(-0.222036f,-0.284426f,-0.075037f,0.929608f)),
            new Pose(19, new Quaternion(0.025855f,-0.627206f,0.053279f,0.776598f), new Quaternion(0.464418f,-0.091219f,-0.252176f,0.84404f), new Quaternion(-0.223237f,-0.148325f,-0.071395f,0.960764f)),
            new Pose(20, new Quaternion(0.047563f,-0.688247f,0.00173f,0.723914f), new Quaternion(0.414365f,-0.026747f,-0.18495f,0.890719f), new Quaternion(-0.224851f,0.003669f,-0.057825f,0.972669f)),
            new Pose(21, new Quaternion(0.064822f,-0.757963f,-0.052879f,0.646911f), new Quaternion(0.357862f,0.049989f,-0.124879f,0.924035f), new Quaternion(-0.222161f,0.162946f,-0.03708f,0.960582f)),
            new Pose(22, new Quaternion(0.077191f,-0.829192f,-0.103127f,0.543918f), new Quaternion(0.297714f,0.138398f,-0.074075f,0.941661f), new Quaternion(-0.214771f,0.321114f,-0.011615f,0.922293f)),
            new Pose(23, new Quaternion(-0.080725f,0.885276f,0.14593f,-0.434136f), new Quaternion(0.230753f,0.229034f,-0.035351f,0.945011f), new Quaternion(-0.203038f,0.46037f,0.024347f,0.863853f)),
            new Pose(24, new Quaternion(-0.08067f,0.915251f,0.164511f,-0.35881f), new Quaternion(0.231346f,0.24583f,-0.031235f,0.940782f), new Quaternion(-0.178078f,0.50802f,0.074226f,0.839461f)),
            new Pose(27, new Quaternion(-0.078459f,0.932267f,0.179312f,-0.304252f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.114173f,0.525395f,0.175459f,0.824705f)),
            new Pose(30, new Quaternion(-0.091884f,0.930499f,0.194032f,-0.296784f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.099426f,0.523915f,0.198278f,0.822382f)),
            new Pose(33, new Quaternion(-0.101766f,0.934112f,0.196852f,-0.279872f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.100415f,0.524027f,0.196749f,0.822558f)),
            // Let the elbow fall while the blade continues its arc past the breastplate.
            new Pose(36, new Quaternion(-0.11420921f,0.91509458f,0.24228028f,-0.30142732f), new Quaternion(0.23803133f,0.24449205f,-0.02115893f,0.93974306f), new Quaternion(-0.11181218f,0.48870060f,0.20186115f,0.84138091f)),
            new Pose(38, new Quaternion(-0.11986167f,0.91323704f,0.28371695f,-0.26671329f), new Quaternion(0.21904840f,0.20984551f,-0.04564324f,0.95178745f), new Quaternion(-0.11715482f,0.52884924f,0.18890150f,0.81909063f)),
            new Pose(40, new Quaternion(-0.14044035f,0.89793278f,0.32045522f,-0.26702375f), new Quaternion(0.22966232f,0.18985411f,-0.05392475f,0.95304919f), new Quaternion(-0.12739174f,0.52020058f,0.17752557f,0.82561939f)),
            new Pose(42, new Quaternion(-0.16593698f,0.89103079f,0.33590027f,-0.25632022f), new Quaternion(0.24179139f,0.15354375f,-0.08003307f,0.95475439f), new Quaternion(-0.14654452f,0.53126714f,0.15085230f,0.82068479f)),
            new Pose(44, new Quaternion(-0.21398173f,0.87933427f,0.34800253f,-0.24469839f), new Quaternion(0.26226820f,0.12852229f,-0.08869665f,0.95227639f), new Quaternion(-0.17277470f,0.52585592f,0.11811930f,0.82442239f)),
            new Pose(46, new Quaternion(-0.26658769f,0.85824168f,0.36677869f,-0.24046958f), new Quaternion(0.28586930f,0.10002496f,-0.09976066f,0.94779827f), new Quaternion(-0.18646526f,0.51324661f,0.11572540f,0.82970854f)),
            new Pose(48, new Quaternion(-0.32481131f,0.82209074f,0.39208204f,-0.25482564f), new Quaternion(0.31153823f,0.06871232f,-0.10544122f,0.94186236f), new Quaternion(-0.18114819f,0.48532439f,0.14723625f,0.84259543f)),
            new Pose(50, new Quaternion(-0.37342623f,0.77664203f,0.43304730f,-0.26429159f), new Quaternion(0.33796040f,0.01928053f,-0.11869686f,0.93344635f), new Quaternion(-0.16386433f,0.48634395f,0.18456989f,0.83818375f)),
            new Pose(51, new Quaternion(-0.37987953f,0.76411080f,0.45734522f,-0.25032296f), new Quaternion(0.34012376f,0.02088806f,-0.13088915f,0.93099278f), new Quaternion(-0.18094740f,0.49243254f,0.16262795f,0.83565566f)),
        };
        static readonly Pose[] back =
        {
            new Pose(0, new Quaternion(-0.192883f,0.831352f,0.247173f,-0.458863f), new Quaternion(0.231192f,0.057108f,-0.079412f,0.967979f), new Quaternion(-0.16726f,0.242345f,0.115518f,0.948656f)),
            new Pose(1, new Quaternion(-0.162611f,0.918988f,0.164934f,-0.319086f), new Quaternion(0.226443f,0.139774f,-0.056747f,0.962271f), new Quaternion(-0.168787f,0.353355f,0.092543f,0.915471f)),
            new Pose(2, new Quaternion(-0.186601f,0.945447f,0.143789f,-0.225022f), new Quaternion(0.229852f,0.206612f,-0.0408f,0.950166f), new Quaternion(-0.161767f,0.447257f,0.099122f,0.874052f)),
            new Pose(3, new Quaternion(-0.206215f,0.927986f,0.184631f,-0.249456f), new Quaternion(0.231102f,0.231132f,-0.034875f,0.944433f), new Quaternion(-0.142687f,0.492986f,0.134071f,0.84772f)),
            new Pose(6, new Quaternion(-0.202255f,0.893817f,0.20537f,-0.343523f), new Quaternion(0.236527f,0.251352f,-0.03044f,0.938057f), new Quaternion(-0.105495f,0.524573f,0.188897f,0.823415f)),
            new Pose(8, new Quaternion(-0.198091f,0.886177f,0.184735f,-0.375931f), new Quaternion(0.27831f,0.248421f,-0.035817f,0.927118f), new Quaternion(-0.099734f,0.523951f,0.197802f,0.822438f)),
            new Pose(9, new Quaternion(-0.198405f,0.895623f,0.170872f,-0.359581f), new Quaternion(0.303376f,0.236626f,-0.042314f,0.922052f), new Quaternion(-0.106675f,0.515308f,0.200286f,0.826416f)),
            new Pose(10, new Quaternion(-0.199444f,0.918768f,0.141932f,-0.309747f), new Quaternion(0.307281f,0.230247f,-0.044913f,0.922251f), new Quaternion(-0.108855f,0.510408f,0.199831f,0.829278f)),
            new Pose(11, new Quaternion(-0.208304f,0.950078f,0.109483f,-0.204877f), new Quaternion(0.277621f,0.23404f,-0.040109f,0.930883f), new Quaternion(-0.105649f,0.512916f,0.197178f,0.82878f)),
            new Pose(12, new Quaternion(-0.216984f,0.964976f,0.135407f,-0.058348f), new Quaternion(0.236618f,0.246176f,-0.031775f,0.939361f), new Quaternion(-0.097622f,0.522025f,0.201965f,0.822904f)),
            new Pose(13, new Quaternion(-0.204048f,0.93879f,0.26269f,0.08962f), new Quaternion(0.215522f,0.258764f,-0.026315f,0.941222f), new Quaternion(-0.086806f,0.53163f,0.216831f,0.814137f)),
            new Pose(14, new Quaternion(-0.182331f,0.883467f,0.391331f,0.181939f), new Quaternion(0.213476f,0.255724f,-0.026791f,0.942505f), new Quaternion(-0.095053f,0.534845f,0.219596f,0.81036f)),
            new Pose(15, new Quaternion(-0.170551f,0.848556f,0.467933f,0.178615f), new Quaternion(0.20998f,0.225074f,-0.033319f,0.950863f), new Quaternion(-0.111412f,0.513077f,0.218667f,0.822511f)),
            new Pose(16, new Quaternion(-0.16504f,0.823429f,0.512822f,0.178159f), new Quaternion(0.205299f,0.205202f,-0.03702f,0.956229f), new Quaternion(-0.126886f,0.498232f,0.21742f,0.829695f)),
            new Pose(17, new Quaternion(-0.159141f,0.819857f,0.522809f,0.170823f), new Quaternion(0.204008f,0.190586f,-0.040017f,0.959404f), new Quaternion(-0.132521f,0.485797f,0.21261f,0.837398f)),
            new Pose(18, new Quaternion(-0.155925f,0.819458f,0.525049f,0.168822f), new Quaternion(0.203342f,0.187104f,-0.040657f,0.960204f), new Quaternion(-0.135893f,0.481122f,0.212063f,0.839693f)),
            new Pose(19, new Quaternion(-0.156955f,0.829621f,0.509638f,0.165418f), new Quaternion(0.208245f,0.185362f,-0.041985f,0.959433f), new Quaternion(-0.129481f,0.475753f,0.211016f,0.844018f)),
            new Pose(20, new Quaternion(-0.184334f,0.843316f,0.467295f,0.190983f), new Quaternion(0.24513f,0.200342f,-0.044965f,0.947498f), new Quaternion(-0.12441f,0.483925f,0.215026f,0.839108f)),
            new Pose(21, new Quaternion(-0.214484f,0.840802f,0.447329f,0.216669f), new Quaternion(0.330068f,0.20335f,-0.055987f,0.920092f), new Quaternion(-0.124422f,0.482183f,0.216947f,0.839615f)),
            new Pose(22, new Quaternion(-0.233554f,0.823694f,0.460148f,0.235043f), new Quaternion(0.410126f,0.202226f,-0.067034f,0.886796f), new Quaternion(-0.123177f,0.474524f,0.214667f,0.844732f)),
            new Pose(23, new Quaternion(-0.231203f,0.818067f,0.47339f,0.230683f), new Quaternion(0.434558f,0.196946f,-0.073526f,0.875765f), new Quaternion(-0.122819f,0.450599f,0.20352f,0.860497f)),
            new Pose(24, new Quaternion(-0.230859f,0.834259f,0.459119f,0.199814f), new Quaternion(0.404307f,0.18928f,-0.073803f,0.891775f), new Quaternion(-0.129877f,0.405825f,0.187908f,0.884946f)),
            new Pose(25, new Quaternion(-0.247873f,0.861455f,0.417963f,0.147519f), new Quaternion(0.344738f,0.178558f,-0.069121f,0.918964f), new Quaternion(-0.13769f,0.341756f,0.175208f,0.912988f)),
            new Pose(26, new Quaternion(-0.270278f,0.886113f,0.369576f,0.071887f), new Quaternion(0.282684f,0.168128f,-0.06121f,0.942378f), new Quaternion(-0.153605f,0.27015f,0.154765f,0.937802f)),
            new Pose(27, new Quaternion(-0.292952f,0.899913f,0.32273f,-0.013458f), new Quaternion(0.243347f,0.155892f,-0.056488f,0.955662f), new Quaternion(-0.168974f,0.191938f,0.126587f,0.958428f)),
            new Pose(28, new Quaternion(-0.308702f,0.902731f,0.28184f,-0.101712f), new Quaternion(0.226897f,0.144408f,-0.055699f,0.961541f), new Quaternion(-0.18108f,0.111927f,0.093985f,0.972548f)),
            new Pose(29, new Quaternion(-0.317658f,0.896069f,0.246903f,-0.1876f), new Quaternion(0.226155f,0.13493f,-0.057886f,0.962963f), new Quaternion(-0.188686f,0.033798f,0.061941f,0.979499f)),
            new Pose(30, new Quaternion(-0.322902f,0.883744f,0.211792f,-0.264337f), new Quaternion(0.225757f,0.128397f,-0.059418f,0.963856f), new Quaternion(-0.192204f,-0.039619f,0.031917f,0.980035f)),
            new Pose(31, new Quaternion(-0.325564f,0.867325f,0.177134f,-0.332235f), new Quaternion(0.225483f,0.123984f,-0.060451f,0.964433f), new Quaternion(-0.192469f,-0.107523f,0.004769f,0.975383f)),
            new Pose(32, new Quaternion(-0.327069f,0.847609f,0.142704f,-0.392709f), new Quaternion(0.225273f,0.120667f,-0.061226f,0.964854f), new Quaternion(-0.190397f,-0.170039f,-0.018958f,0.966683f)),
            new Pose(33, new Quaternion(-0.326586f,0.825689f,0.109095f,-0.446853f), new Quaternion(0.225099f,0.117937f,-0.061863f,0.965191f), new Quaternion(-0.186668f,-0.227277f,-0.03979f,0.954943f)),
            new Pose(36, new Quaternion(-0.321136f,0.742036f,0.006713f,-0.588396f), new Quaternion(0.224191f,0.104115f,-0.065077f,0.96678f), new Quaternion(-0.171473f,-0.373973f,-0.084682f,0.907508f)),
            new Pose(39, new Quaternion(0.307881f,-0.658763f,0.065595f,0.683328f), new Quaternion(0.223538f,0.094575f,-0.067285f,0.96776f), new Quaternion(-0.160064f,-0.465636f,-0.105173f,0.864003f)),
            new Pose(42, new Quaternion(0.294262f,-0.606643f,0.087442f,0.733313f), new Quaternion(0.223923f,0.100159f,-0.065994f,0.967198f), new Quaternion(-0.16384f,-0.49676f,-0.097809f,0.846652f)),
            new Pose(45, new Quaternion(0.285471f,-0.559142f,0.097327f,0.772266f), new Quaternion(0.224191f,0.104113f,-0.065078f,0.96678f), new Quaternion(-0.185087f,-0.500585f,-0.061894f,0.843402f)),
            new Pose(48, new Quaternion(0.287115f,-0.527713f,0.139871f,0.787096f), new Quaternion(0.224373f,0.106827f,-0.064448f,0.966484f), new Quaternion(-0.214195f,-0.490269f,-0.010436f,0.844777f)),
            new Pose(50, new Quaternion(0.28114f,-0.525611f,0.165649f,0.785655f), new Quaternion(0.225088f,0.11776f,-0.061904f,0.965213f), new Quaternion(-0.222593f,-0.472822f,0.008834f,0.852534f)),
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
        static readonly Pose[] crossTurn =
        {
            new Pose(0, new Quaternion(-0.1281567f,0.8909632f,0.3968324f,-0.1796788f), new Quaternion(0.3596858f,0.1935650f,-0.0658112f,0.9103997f), new Quaternion(-0.2153300f,0.4502913f,0.0915008f,0.8616834f)),
            new Pose(1, new Quaternion(-0.1504435f,0.9392906f,0.2310199f,-0.2042785f), new Quaternion(0.2823364f,0.1933208f,-0.0538297f,0.9380915f), new Quaternion(-0.1749355f,0.4189874f,0.1457398f,0.8789807f)),
            new Pose(2, new Quaternion(-0.1265659f,0.9664681f,0.1432454f,-0.1714677f), new Quaternion(0.2748631f,0.2015647f,-0.0502553f,0.9387739f), new Quaternion(-0.0901417f,0.4155808f,0.1716615f,0.8886503f)),
            new Pose(3, new Quaternion(-0.0243931f,0.9856388f,0.1309765f,-0.1037611f), new Quaternion(0.3290024f,0.1934792f,-0.0614499f,0.9222511f), new Quaternion(0.0377278f,0.4011917f,0.1493944f,0.9029414f)),
            new Pose(4, new Quaternion(0.0858884f,0.9784467f,0.1833347f,-0.0406650f), new Quaternion(0.4129934f,0.1712711f,-0.0838316f,0.8905476f), new Quaternion(0.1234055f,0.3832561f,0.0702932f,0.9126581f)),
            new Pose(5, new Quaternion(0.1238443f,0.9589608f,0.2544253f,0.0180135f), new Quaternion(0.5026078f,0.1574376f,-0.1046528f,0.8435915f), new Quaternion(0.1476831f,0.3917215f,0.0020950f,0.9081518f)),
            new Pose(6, new Quaternion(0.0837470f,0.9365796f,0.3320208f,0.0746144f), new Quaternion(0.5991300f,0.1488872f,-0.1217721f,0.7772049f), new Quaternion(0.1527772f,0.4217895f,-0.0050654f,0.8937153f)),
            new Pose(7, new Quaternion(-0.0283543f,0.9097369f,0.3995048f,0.1094106f), new Quaternion(0.6709154f,0.1493065f,-0.1249135f,0.7155255f), new Quaternion(0.1422123f,0.4743268f,0.0299333f,0.8682706f)),
            new Pose(8, new Quaternion(-0.1455766f,0.8703744f,0.4559499f,0.1156091f), new Quaternion(0.7078816f,0.1585801f,-0.1144291f,0.6787208f), new Quaternion(0.1234250f,0.5341728f,0.0745583f,0.8329866f)),
            new Pose(9, new Quaternion(-0.2381557f,0.8032868f,0.5320559f,0.1221832f), new Quaternion(0.7299908f,0.1693257f,-0.1003642f,0.6544992f), new Quaternion(0.1104665f,0.5882302f,0.1153387f,0.7927669f)),
            new Pose(10, new Quaternion(-0.3052355f,0.6960478f,0.6372129f,0.1277048f), new Quaternion(0.7388822f,0.1815360f,-0.0851974f,0.6433033f), new Quaternion(0.1032390f,0.6336137f,0.1591449f,0.7500322f)),
            new Pose(11, new Quaternion(-0.3319400f,0.5658779f,0.7441309f,0.1259656f), new Quaternion(0.7213132f,0.1930454f,-0.0764141f,0.6607583f), new Quaternion(0.0845162f,0.6570170f,0.2060080f,0.7202405f)),
            new Pose(12, new Quaternion(-0.3210377f,0.4426468f,0.8263171f,0.1349024f), new Quaternion(0.6675163f,0.2076833f,-0.0708843f,0.7115231f), new Quaternion(0.0578921f,0.6499672f,0.2356026f,0.7201962f)),
            new Pose(13, new Quaternion(-0.2865828f,0.3797638f,0.8660288f,0.1537657f), new Quaternion(0.5768676f,0.2195935f,-0.0675972f,0.7838578f), new Quaternion(0.0378674f,0.6154602f,0.2413242f,0.7493580f)),
            new Pose(14, new Quaternion(-0.2588428f,0.3830212f,0.8651929f,0.1942587f), new Quaternion(0.4591698f,0.2322952f,-0.0575363f,0.8555066f), new Quaternion(0.0211588f,0.5801974f,0.2354456f,0.7794156f)),
            new Pose(15, new Quaternion(-0.2403285f,0.4240767f,0.8350750f,0.2550506f), new Quaternion(0.3389586f,0.2493970f,-0.0412941f,0.9062025f), new Quaternion(-0.0253157f,0.5692925f,0.2150821f,0.7930983f)),
        };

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

        static readonly Pose[] finish =
        {
            new Pose(0, new Quaternion(0.112463f,-0.514723f,-0.000876f,0.849948f), new Quaternion(0.359455f,-0.117082f,-0.205221f,0.902756f), new Quaternion(-0.20301f,-0.121302f,0.088751f,0.967572f)),
            new Pose(1, new Quaternion(0.065167f,-0.668158f,-0.007734f,0.74112f), new Quaternion(0.358836f,-0.018919f,-0.156111f,0.920059f), new Quaternion(-0.190842f,-0.003083f,0.084738f,0.977952f)),
            new Pose(2, new Quaternion(-0.026976f,0.850572f,0.005559f,-0.525136f), new Quaternion(0.411878f,0.091842f,-0.121973f,0.898356f), new Quaternion(-0.184531f,0.127465f,0.060042f,0.972675f)),
            new Pose(3, new Quaternion(-0.033285f,0.936594f,0.051645f,-0.344987f), new Quaternion(0.515451f,0.156261f,-0.107144f,0.835711f), new Quaternion(-0.169268f,0.248371f,0.051194f,0.952386f)),
            new Pose(4, new Quaternion(-0.091282f,0.942138f,0.171731f,-0.273042f), new Quaternion(0.616147f,0.178921f,-0.098659f,0.760669f), new Quaternion(-0.13577f,0.362563f,0.073609f,0.919074f)),
            // Fold the elbow toward the trailing hip before the lift.
            // Age five is also the target for the linked entry. Rejoin the
            // original wind-up at fourteen, two ticks ahead of impact.
            new Pose(5, new Quaternion(0.0420814f,0.9475341f,0.2928353f,-0.1210610f), new Quaternion(0.6768540f,0.1532466f,-0.1211619f,0.7097211f), new Quaternion(-0.0047819f,0.4197717f,0.0685487f,0.9050248f)),
            new Pose(6, new Quaternion(-0.0475898f,0.9480437f,0.3107634f,0.0487277f), new Quaternion(0.7266830f,0.1396074f,-0.1330865f,0.6593403f), new Quaternion(0.0490441f,0.4774568f,-0.0239305f,0.8769589f)),
            new Pose(7, new Quaternion(-0.1235358f,0.9466041f,0.2797366f,0.1021128f), new Quaternion(0.7365941f,0.1351472f,-0.1372939f,0.6483169f), new Quaternion(0.0472148f,0.4848119f,-0.0566016f,0.8715070f)),
            new Pose(8, new Quaternion(-0.1198253f,0.9606416f,0.2501409f,0.0154619f), new Quaternion(0.7371199f,0.1359419f,-0.1363626f,0.6477493f), new Quaternion(0.0011799f,0.4953308f,-0.0328762f,0.8680813f)),
            new Pose(9, new Quaternion(-0.1561643f,0.9426639f,0.2857905f,-0.0729470f), new Quaternion(0.7359753f,0.1447603f,-0.1266152f,0.6491174f), new Quaternion(-0.1031812f,0.5132786f,0.0036964f,0.8519889f)),
            new Pose(10, new Quaternion(-0.2166257f,0.9131809f,0.3341197f,-0.0868209f), new Quaternion(0.7005943f,0.1610246f,-0.1125431f,0.6859831f), new Quaternion(-0.1534973f,0.5260229f,0.0260346f,0.8360985f)),
            new Pose(11, new Quaternion(-0.2814129f,0.8737449f,0.3857353f,-0.0926555f), new Quaternion(0.6555944f,0.1754280f,-0.1011985f,0.7274475f), new Quaternion(-0.2052940f,0.5326237f,0.0499811f,0.8195537f)),
            new Pose(12, new Quaternion(-0.3316966f,0.8305964f,0.4461858f,0.0317056f), new Quaternion(0.5735270f,0.1995440f,-0.0822566f,0.7902422f), new Quaternion(-0.1950394f,0.5518674f,0.0459683f,0.8094992f)),
            new Pose(13, new Quaternion(-0.3419652f,0.7567479f,0.5335137f,0.1604856f), new Quaternion(0.4758177f,0.2227968f,-0.0636606f,0.8484730f), new Quaternion(-0.1674268f,0.5703889f,0.0651980f,0.8014823f)),
            new Pose(14, new Quaternion(-0.315469f,0.64503f,0.640554f,0.272224f), new Quaternion(0.371004f,0.249785f,-0.043662f,0.89334f), new Quaternion(-0.138643f,0.586514f,0.104782f,0.791075f)),
            new Pose(15, new Quaternion(-0.272462f,0.523318f,0.742872f,0.316296f), new Quaternion(0.289276f,0.260214f,-0.033215f,0.9206f), new Quaternion(-0.125513f,0.585355f,0.146607f,0.787472f)),
            new Pose(16, new Quaternion(-0.225872f,0.444714f,0.807857f,0.313971f), new Quaternion(0.249366f,0.262696f,-0.028794f,0.931654f), new Quaternion(-0.138514f,0.582749f,0.16277f,0.784043f)),
            new Pose(17, new Quaternion(-0.227601f,0.40794f,0.825711f,0.316203f), new Quaternion(0.251964f,0.263157f,-0.028917f,0.93082f), new Quaternion(-0.151695f,0.583099f,0.173117f,0.779111f)),
            new Pose(18, new Quaternion(-0.240531f,0.414292f,0.814944f,0.326148f), new Quaternion(0.254124f,0.263352f,-0.029068f,0.930173f), new Quaternion(-0.16873f,0.581567f,0.187653f,0.773367f)),
            new Pose(19, new Quaternion(-0.268168f,0.450853f,0.770619f,0.361889f), new Quaternion(0.270014f,0.261925f,-0.030955f,0.926029f), new Quaternion(-0.166339f,0.578707f,0.191555f,0.775071f)),
            new Pose(20, new Quaternion(-0.277226f,0.507064f,0.715088f,0.393294f), new Quaternion(0.293524f,0.259341f,-0.033869f,0.919477f), new Quaternion(-0.150496f,0.573101f,0.193355f,0.781997f)),
            new Pose(21, new Quaternion(-0.269294f,0.568228f,0.656905f,0.416021f), new Quaternion(0.318133f,0.256772f,-0.036847f,0.911867f), new Quaternion(-0.136668f,0.564823f,0.198668f,0.789194f)),
            new Pose(22, new Quaternion(-0.249528f,0.63328f,0.602402f,0.416898f), new Quaternion(0.34237f,0.251793f,-0.040666f,0.904284f), new Quaternion(-0.112766f,0.555837f,0.200179f,0.79891f)),
            new Pose(23, new Quaternion(-0.222792f,0.692389f,0.550446f,0.409841f), new Quaternion(0.363882f,0.246936f,-0.044305f,0.897023f), new Quaternion(-0.092427f,0.545702f,0.204299f,0.807421f)),
            new Pose(24, new Quaternion(-0.191784f,0.745115f,0.500788f,0.396527f), new Quaternion(0.383023f,0.242328f,-0.047735f,0.890108f), new Quaternion(-0.074747f,0.535171f,0.210408f,0.814698f)),
            new Pose(25, new Quaternion(-0.155957f,0.795686f,0.448964f,0.37549f), new Quaternion(0.39523f,0.237382f,-0.050864f,0.885921f), new Quaternion(-0.062743f,0.524667f,0.206237f,0.823562f)),
            new Pose(27, new Quaternion(-0.152105f,0.835167f,0.419748f,0.321203f), new Quaternion(0.349879f,0.24218f,-0.045028f,0.903828f), new Quaternion(-0.100252f,0.524009f,0.197002f,0.822529f)),
            new Pose(30, new Quaternion(-0.149461f,0.861431f,0.36427f,0.32079f), new Quaternion(0.268904f,0.249125f,-0.034607f,0.929747f), new Quaternion(-0.103279f,0.524341f,0.192325f,0.82305f)),
            new Pose(33, new Quaternion(-0.154584f,0.868745f,0.34359f,0.321452f), new Quaternion(0.233465f,0.251546f,-0.030046f,0.938784f), new Quaternion(-0.103103f,0.524322f,0.192596f,0.823021f)),
            new Pose(36, new Quaternion(-0.158555f,0.87435f,0.338999f,0.308952f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.104808f,0.524502f,0.18996f,0.823303f)),
            new Pose(39, new Quaternion(-0.163508f,0.883422f,0.333072f,0.286172f), new Quaternion(0.231456f,0.249181f,-0.03041f,0.9399f), new Quaternion(-0.109113f,0.524933f,0.183298f,0.823979f)),
            new Pose(42, new Quaternion(-0.168073f,0.897177f,0.326922f,0.244841f), new Quaternion(0.231016f,0.23624f,-0.033588f,0.943236f), new Quaternion(-0.115925f,0.525544f,0.172742f,0.824939f)),
            new Pose(45, new Quaternion(-0.180139f,0.902313f,0.335991f,0.201223f), new Quaternion(0.230863f,0.232f,-0.034626f,0.944288f), new Quaternion(-0.121324f,0.525968f,0.164361f,0.825605f)),
            new Pose(48, new Quaternion(-0.192575f,0.904005f,0.34629f,0.160543f), new Quaternion(0.231163f,0.240414f,-0.032565f,0.942181f), new Quaternion(-0.126758f,0.526341f,0.155914f,0.826189f)),
            new Pose(51, new Quaternion(-0.207527f,0.909309f,0.345223f,0.104453f), new Quaternion(0.231272f,0.243608f,-0.031781f,0.94136f), new Quaternion(-0.130904f,0.526588f,0.149462f,0.826578f)),
            new Pose(52, new Quaternion(-0.212542f,0.910545f,0.344337f,0.084653f), new Quaternion(0.231283f,0.243944f,-0.031698f,0.941273f), new Quaternion(-0.131626f,0.526628f,0.148337f,0.82664f)),
        };
        static readonly Pose[] kick =
        {
            new Pose(0, new Quaternion(0.288467f,-0.545849f,-0.029972f,0.78609f), new Quaternion(0.238182f,0.070517f,-0.078108f,0.965503f), new Quaternion(-0.208697f,-0.299933f,0.06354f,0.928681f)),
            new Pose(1, new Quaternion(0.290183f,-0.522407f,0.137791f,0.789873f), new Quaternion(0.221062f,0.060847f,-0.075022f,0.970464f), new Quaternion(-0.219614f,-0.34356f,0.042997f,0.912079f)),
            new Pose(2, new Quaternion(0.274212f,-0.466502f,0.248046f,0.803528f), new Quaternion(0.220339f,0.051625f,-0.077119f,0.970999f), new Quaternion(-0.224145f,-0.383445f,0.039951f,0.89506f)),
            new Pose(3, new Quaternion(0.230993f,-0.38199f,0.320168f,0.835595f), new Quaternion(0.219535f,0.041641f,-0.07938f,0.971478f), new Quaternion(-0.229378f,-0.428041f,0.035766f,0.873434f)),
            new Pose(4, new Quaternion(0.183921f,-0.308211f,0.381499f,0.851844f), new Quaternion(0.219035f,0.035574f,-0.080749f,0.971719f), new Quaternion(-0.232316f,-0.471346f,0.02678f,0.850379f)),
            new Pose(5, new Quaternion(0.140351f,-0.254155f,0.430019f,0.854863f), new Quaternion(0.218919f,0.034181f,-0.081063f,0.971769f), new Quaternion(-0.23394f,-0.505905f,0.01838f,0.830057f)),
            new Pose(6, new Quaternion(0.098989f,-0.208539f,0.470947f,0.851423f), new Quaternion(0.218605f,0.030435f,-0.081906f,0.971894f), new Quaternion(-0.231819f,-0.535241f,0.006055f,0.812244f)),
            new Pose(7, new Quaternion(0.055219f,-0.151136f,0.51201f,0.843774f), new Quaternion(0.21794f,0.022622f,-0.08366f,0.972107f), new Quaternion(-0.221188f,-0.564705f,-0.017388f,0.79491f)),
            new Pose(8, new Quaternion(0.005801f,-0.080822f,0.552957f,0.829261f), new Quaternion(0.216901f,0.010736f,-0.086318f,0.972311f), new Quaternion(-0.190526f,-0.581236f,-0.062891f,0.788612f)),
            new Pose(9, new Quaternion(-0.05422f,-0.000746f,0.59566f,0.801404f), new Quaternion(0.213933f,-0.021364f,-0.093431f,0.972135f), new Quaternion(-0.143645f,-0.574617f,-0.126983f,0.795649f)),
            new Pose(10, new Quaternion(-0.131867f,0.096924f,0.624072f,0.764036f), new Quaternion(0.204678f,-0.108583f,-0.112266f,0.966288f), new Quaternion(-0.102151f,-0.581545f,-0.182359f,0.786204f)),
            new Pose(11, new Quaternion(-0.196512f,0.19075f,0.63167f,0.725252f), new Quaternion(0.194243f,-0.191439f,-0.129485f,0.953338f), new Quaternion(-0.079296f,-0.579284f,-0.212784f,0.782857f)),
            new Pose(12, new Quaternion(-0.244869f,0.25791f,0.629406f,0.69092f), new Quaternion(0.188375f,-0.233082f,-0.137882f,0.944021f), new Quaternion(-0.068692f,-0.577872f,-0.226858f,0.780949f)),
            new Pose(13, new Quaternion(-0.285083f,0.292409f,0.629933f,0.660612f), new Quaternion(0.185617f,-0.251668f,-0.141573f,0.939237f), new Quaternion(-0.065128f,-0.577355f,-0.231581f,0.78025f)),
            new Pose(14, new Quaternion(-0.300141f,0.301867f,0.629542f,0.649976f), new Quaternion(0.185617f,-0.251668f,-0.141573f,0.939237f), new Quaternion(-0.067719f,-0.577733f,-0.228147f,0.780761f)),
            new Pose(15, new Quaternion(-0.29798f,0.294364f,0.634326f,0.64976f), new Quaternion(0.185617f,-0.251668f,-0.141573f,0.939237f), new Quaternion(-0.069755f,-0.578022f,-0.225448f,0.781152f)),
            new Pose(18, new Quaternion(-0.211137f,0.22457f,0.638821f,0.70491f), new Quaternion(0.185617f,-0.251668f,-0.141573f,0.939237f), new Quaternion(-0.107925f,-0.582155f,-0.174616f,0.786738f)),
            new Pose(19, new Quaternion(-0.158042f,0.176778f,0.63774f,0.732844f), new Quaternion(0.187881f,-0.236456f,-0.138555f,0.943182f), new Quaternion(-0.142622f,-0.583796f,-0.128022f,0.788956f)),
            new Pose(20, new Quaternion(-0.092835f,0.11015f,0.629558f,0.763483f), new Quaternion(0.193298f,-0.198352f,-0.130891f,0.951924f), new Quaternion(-0.17797f,-0.583381f,-0.080178f,0.788394f)),
            new Pose(21, new Quaternion(-0.025038f,0.031901f,0.6084f,0.792594f), new Quaternion(0.20054f,-0.143009f,-0.119502f,0.961796f), new Quaternion(-0.207041f,-0.581435f,-0.040537f,0.785764f)),
            new Pose(22, new Quaternion(0.033818f,-0.046632f,0.572413f,0.81794f), new Quaternion(0.207903f,-0.080007f,-0.106174f,0.969073f), new Quaternion(-0.222913f,-0.579748f,-0.018781f,0.783485f)),
            new Pose(23, new Quaternion(0.085935f,-0.124704f,0.520257f,0.840474f), new Quaternion(0.213916f,-0.021544f,-0.093471f,0.972131f), new Quaternion(-0.226963f,-0.56882f,-0.010422f,0.790457f)),
            new Pose(24, new Quaternion(0.131665f,-0.196994f,0.456258f,0.857722f), new Quaternion(0.21819f,0.025545f,-0.083005f,0.972034f), new Quaternion(-0.225762f,-0.548775f,-0.006742f,0.80488f)),
            new Pose(25, new Quaternion(0.167071f,-0.256747f,0.389046f,0.868799f), new Quaternion(0.221015f,0.060239f,-0.075161f,0.970502f), new Quaternion(-0.223824f,-0.527746f,-0.004042f,0.819372f)),
            new Pose(26, new Quaternion(0.188705f,-0.294624f,0.32904f,0.877109f), new Quaternion(0.222562f,0.080848f,-0.070447f,0.969003f), new Quaternion(-0.223139f,-0.512823f,-0.001151f,0.828987f)),
            new Pose(27, new Quaternion(0.202439f,-0.310668f,0.277987f,0.886131f), new Quaternion(0.223393f,0.092494f,-0.067766f,0.967961f), new Quaternion(-0.222575f,-0.51042f,-0.001424f,0.83062f)),
            new Pose(30, new Quaternion(0.235395f,-0.294127f,0.161967f,0.912056f), new Quaternion(0.224481f,0.108454f,-0.06407f,0.966303f), new Quaternion(-0.198144f,-0.540553f,-0.046075f,0.816345f)),
            new Pose(33, new Quaternion(0.288956f,-0.33599f,0.097584f,0.891119f), new Quaternion(0.227112f,0.151386f,-0.054008f,0.960513f), new Quaternion(-0.171533f,-0.570217f,-0.088084f,0.798542f)),
            new Pose(35, new Quaternion(0.327395f,-0.375962f,0.064403f,0.864475f), new Quaternion(0.22792f,0.166217f,-0.050491f,0.958058f), new Quaternion(-0.158892f,-0.570991f,-0.105835f,0.798449f)),
        };
        static readonly Pose[] kickF =
        {
            new Pose(0, new Quaternion(0.140607f,-0.618572f,0.01724f,0.772853f), new Quaternion(0.209342f,-0.066686f,-0.103308f,0.970081f), new Quaternion(-0.192593f,-0.086755f,0.011956f,0.977363f)),
            new Pose(1, new Quaternion(0.02682f,0.798032f,0.013303f,-0.601871f), new Quaternion(0.300818f,0.036712f,-0.110157f,0.946586f), new Quaternion(-0.191281f,0.031575f,-0.01193f,0.980955f)),
            new Pose(2, new Quaternion(-0.007129f,0.889135f,0.135976f,-0.436919f), new Quaternion(0.347127f,0.139386f,-0.084944f,0.923503f), new Quaternion(-0.189153f,0.15455f,0.0255f,0.969374f)),
            new Pose(3, new Quaternion(-0.091397f,0.907836f,0.192257f,-0.361272f), new Quaternion(0.309903f,0.184537f,-0.060904f,0.930697f), new Quaternion(-0.178279f,0.253007f,0.071906f,0.948174f)),
            new Pose(4, new Quaternion(-0.140566f,0.9169f,0.23679f,-0.288904f), new Quaternion(0.27205f,0.212329f,-0.045874f,0.937444f), new Quaternion(-0.163135f,0.342923f,0.108409f,0.918716f)),
            new Pose(5, new Quaternion(-0.160856f,0.921376f,0.26655f,-0.232685f), new Quaternion(0.248051f,0.226431f,-0.038424f,0.941129f), new Quaternion(-0.148502f,0.41569f,0.132548f,0.887457f)),
            new Pose(6, new Quaternion(-0.17164f,0.925485f,0.27835f,-0.19115f), new Quaternion(0.23483f,0.233735f,-0.034721f,0.942877f), new Quaternion(-0.138499f,0.470164f,0.14417f,0.859639f)),
            new Pose(9, new Quaternion(-0.206282f,0.937744f,0.207546f,-0.187104f), new Quaternion(0.230663f,0.226643f,-0.035934f,0.945588f), new Quaternion(-0.153257f,0.525598f,0.114605f,0.82893f)),
            new Pose(12, new Quaternion(-0.308321f,0.91001f,0.114097f,-0.252589f), new Quaternion(0.229965f,0.209267f,-0.040158f,0.949584f), new Quaternion(-0.198001f,0.52236f,0.043451f,0.82828f)),
            new Pose(13, new Quaternion(-0.333846f,0.898358f,0.096286f,-0.268756f), new Quaternion(0.2301f,0.212484f,-0.039378f,0.94887f), new Quaternion(-0.211597f,0.521873f,0.021776f,0.826076f)),
            new Pose(14, new Quaternion(-0.353399f,0.89265f,0.075192f,-0.269504f), new Quaternion(0.230469f,0.221624f,-0.037157f,0.946777f), new Quaternion(-0.223608f,0.523692f,0.003302f,0.822031f)),
            new Pose(15, new Quaternion(-0.362939f,0.890981f,0.048791f,-0.268416f), new Quaternion(0.230486f,0.222054f,-0.037053f,0.946676f), new Quaternion(-0.230991f,0.522749f,-0.008497f,0.820551f)),
            new Pose(16, new Quaternion(-0.360135f,0.886932f,0.0343f,-0.28719f), new Quaternion(0.229888f,0.207455f,-0.040596f,0.949982f), new Quaternion(-0.23119f,0.515944f,-0.010849f,0.824764f)),
            new Pose(17, new Quaternion(-0.344691f,0.881486f,0.039385f,-0.320342f), new Quaternion(0.228887f,0.185414f,-0.045906f,0.954529f), new Quaternion(-0.225887f,0.504777f,-0.005532f,0.833153f)),
            new Pose(18, new Quaternion(-0.333191f,0.883379f,0.045568f,-0.32642f), new Quaternion(0.228458f,0.176684f,-0.047995f,0.956183f), new Quaternion(-0.223209f,0.503321f,-0.001515f,0.834771f)),
            new Pose(19, new Quaternion(-0.324585f,0.8896f,0.053581f,-0.316837f), new Quaternion(0.228477f,0.177066f,-0.047904f,0.956112f), new Quaternion(-0.220233f,0.508138f,0.004649f,0.832629f)),
            new Pose(21, new Quaternion(-0.307286f,0.905167f,0.083919f,-0.281435f), new Quaternion(0.228992f,0.187608f,-0.045379f,0.9541f), new Quaternion(-0.199259f,0.519676f,0.041019f,0.82979f)),
            new Pose(24, new Quaternion(-0.278073f,0.918785f,0.16183f,-0.228739f), new Quaternion(0.230328f,0.218064f,-0.038023f,0.947603f), new Quaternion(-0.144545f,0.527177f,0.128181f,0.827503f)),
            new Pose(27, new Quaternion(-0.22551f,0.920585f,0.241097f,-0.208664f), new Quaternion(0.230796f,0.230172f,-0.035073f,0.944735f), new Quaternion(-0.113604f,0.525346f,0.17634f,0.824627f)),
            new Pose(30, new Quaternion(-0.187951f,0.910426f,0.273815f,-0.246625f), new Quaternion(0.230068f,0.211703f,-0.039567f,0.949044f), new Quaternion(-0.113908f,0.499843f,0.181041f,0.839289f)),
            new Pose(33, new Quaternion(-0.181842f,0.882791f,0.241312f,-0.359696f), new Quaternion(0.229431f,0.197061f,-0.043106f,0.952192f), new Quaternion(-0.138451f,0.38861f,0.159714f,0.896831f)),
            new Pose(34, new Quaternion(-0.180558f,0.862893f,0.223279f,-0.415885f), new Quaternion(0.229082f,0.189511f,-0.044922f,0.953724f), new Quaternion(-0.147981f,0.331103f,0.151432f,0.919533f)),
            new Pose(35, new Quaternion(-0.180441f,0.834566f,0.202479f,-0.479523f), new Quaternion(0.228594f,0.179407f,-0.047344f,0.955676f), new Quaternion(-0.157747f,0.264392f,0.142856f,0.94064f)),
            new Pose(36, new Quaternion(-0.181192f,0.797809f,0.177386f,-0.546996f), new Quaternion(0.227954f,0.166872f,-0.050335f,0.957944f), new Quaternion(-0.167772f,0.190019f,0.133295f,0.958112f)),
            new Pose(37, new Quaternion(-0.181745f,0.754464f,0.14864f,-0.612911f), new Quaternion(0.22722f,0.153312f,-0.053553f,0.960208f), new Quaternion(-0.177865f,0.11108f,0.121096f,0.970238f)),
            new Pose(38, new Quaternion(-0.18572f,0.707191f,0.122848f,-0.671042f), new Quaternion(0.226541f,0.141444f,-0.056354f,0.962028f), new Quaternion(-0.186848f,0.033898f,0.107786f,0.975869f)),
            new Pose(39, new Quaternion(0.192219f,-0.660644f,-0.09901f,0.718887f), new Quaternion(0.225977f,0.131986f,-0.058577f,0.963371f), new Quaternion(-0.194225f,-0.037578f,0.093611f,0.975757f)),
            new Pose(42, new Quaternion(0.214458f,-0.552463f,-0.036729f,0.804639f), new Quaternion(0.224786f,0.113084f,-0.062994f,0.965772f), new Quaternion(-0.205234f,-0.203129f,0.049134f,0.95614f)),
            new Pose(45, new Quaternion(0.230363f,-0.518418f,-0.006327f,0.82349f), new Quaternion(0.224518f,0.109017f,-0.063939f,0.966239f), new Quaternion(-0.204624f,-0.285636f,0.017456f,0.936075f)),
            new Pose(48, new Quaternion(0.237883f,-0.547672f,-0.009089f,0.802112f), new Quaternion(0.225126f,0.118355f,-0.061765f,0.96514f), new Quaternion(-0.201756f,-0.307064f,0.002921f,0.930053f)),
            new Pose(51, new Quaternion(0.246989f,-0.5936f,-0.026865f,0.76545f), new Quaternion(0.226026f,0.132796f,-0.058387f,0.963259f), new Quaternion(-0.200704f,-0.308012f,-0.000499f,0.929971f)),
            new Pose(52, new Quaternion(0.249844f,-0.61209f,-0.036233f,0.749407f), new Quaternion(0.226448f,0.139857f,-0.056728f,0.96226f), new Quaternion(-0.200298f,-0.30445f,-0.000985f,0.93123f)),
        };
        static readonly Pose[] kickU =
        {
            new Pose(0, new Quaternion(0.339294f,-0.455165f,-0.001403f,0.823227f), new Quaternion(0.235638f,0.15369f,-0.055352f,0.958014f), new Quaternion(-0.219337f,-0.473418f,0.009299f,0.853042f)),
            new Pose(1, new Quaternion(0.273195f,-0.383702f,0.159747f,0.867535f), new Quaternion(0.224516f,0.108982f,-0.063948f,0.966243f), new Quaternion(-0.219498f,-0.525492f,-0.010186f,0.821934f)),
            new Pose(2, new Quaternion(0.19586f,-0.318456f,0.261697f,0.889797f), new Quaternion(0.222676f,0.082417f,-0.070087f,0.968871f), new Quaternion(-0.217714f,-0.559409f,-0.021018f,0.799513f)),
            new Pose(3, new Quaternion(0.153518f,-0.26967f,0.298122f,0.902681f), new Quaternion(0.22237f,0.078212f,-0.071052f,0.969219f), new Quaternion(-0.220191f,-0.57124f,-0.020376f,0.790434f)),
            new Pose(6, new Quaternion(0.067511f,-0.164818f,0.364155f,0.914149f), new Quaternion(0.221421f,0.065521f,-0.073956f,0.97016f), new Quaternion(-0.223985f,-0.579618f,-0.017309f,0.783309f)),
            new Pose(9, new Quaternion(0.015597f,-0.117898f,0.386041f,0.914784f), new Quaternion(0.21794f,0.022624f,-0.08366f,0.972107f), new Quaternion(-0.227196f,-0.579217f,-0.012897f,0.782767f)),
            new Pose(10, new Quaternion(0.003835f,-0.105795f,0.39124f,0.914179f), new Quaternion(0.215951f,0.000187f,-0.088667f,0.97237f), new Quaternion(-0.228369f,-0.579066f,-0.011284f,0.782562f)),
            new Pose(11, new Quaternion(-0.002595f,-0.08927f,0.408633f,0.908319f), new Quaternion(0.213294f,-0.02796f,-0.094881f,0.971968f), new Quaternion(-0.230522f,-0.578781f,-0.008323f,0.782178f)),
            new Pose(12, new Quaternion(-0.00706f,-0.083049f,0.435734f,0.896208f), new Quaternion(0.211318f,-0.047748f,-0.099205f,0.971197f), new Quaternion(-0.232654f,-0.578492f,-0.005389f,0.781787f)),
            new Pose(13, new Quaternion(-0.012168f,-0.09872f,0.477894f,0.872768f), new Quaternion(0.211087f,-0.050006f,-0.099696f,0.971083f), new Quaternion(-0.232906f,-0.578457f,-0.005043f,0.78174f)),
            new Pose(14, new Quaternion(-0.003602f,-0.12885f,0.519573f,0.844647f), new Quaternion(0.21302f,-0.030758f,-0.095494f,0.971883f), new Quaternion(-0.23082f,-0.578741f,-0.007913f,0.782124f)),
            new Pose(15, new Quaternion(0.042654f,-0.162691f,0.557945f,0.812656f), new Quaternion(0.216277f,0.003778f,-0.087869f,0.972363f), new Quaternion(-0.225152f,-0.574676f,-0.014454f,0.786667f)),
            new Pose(16, new Quaternion(0.117169f,-0.198324f,0.580867f,0.780726f), new Quaternion(0.219853f,0.045553f,-0.078495f,0.971302f), new Quaternion(-0.210379f,-0.55984f,-0.031582f,0.800826f)),
            new Pose(17, new Quaternion(0.195964f,-0.266653f,0.572515f,0.750147f), new Quaternion(0.223685f,0.096697f,-0.066795f,0.96755f), new Quaternion(-0.183191f,-0.529357f,-0.067693f,0.825615f)),
            new Pose(18, new Quaternion(0.243923f,-0.325823f,0.551139f,0.728414f), new Quaternion(0.225781f,0.128784f,-0.059328f,0.963804f), new Quaternion(-0.152333f,-0.508315f,-0.116783f,0.839507f)),
            new Pose(21, new Quaternion(0.145848f,-0.264691f,0.61879f,0.725097f), new Quaternion(0.22267f,0.082339f,-0.070105f,0.968878f), new Quaternion(-0.082261f,-0.558227f,-0.214264f,0.797312f)),
            new Pose(24, new Quaternion(0.104265f,-0.213347f,0.648507f,0.723222f), new Quaternion(0.219301f,0.038787f,-0.080024f,0.971596f), new Quaternion(-0.072983f,-0.576743f,-0.221637f,0.782891f)),
            new Pose(25, new Quaternion(0.147539f,-0.258956f,0.625392f,0.721151f), new Quaternion(0.219747f,0.044245f,-0.078791f,0.971363f), new Quaternion(-0.081888f,-0.550353f,-0.216904f,0.802096f)),
            new Pose(26, new Quaternion(0.205363f,-0.327298f,0.583576f,0.714242f), new Quaternion(0.220888f,0.058597f,-0.075534f,0.970603f), new Quaternion(-0.095977f,-0.502202f,-0.209377f,0.833513f)),
            new Pose(27, new Quaternion(0.248159f,-0.394072f,0.5389f,0.701934f), new Quaternion(0.221576f,0.067558f,-0.073491f,0.97002f), new Quaternion(-0.109802f,-0.443917f,-0.202858f,0.865869f)),
            new Pose(28, new Quaternion(0.279563f,-0.457154f,0.492297f,0.685929f), new Quaternion(0.22236f,0.078076f,-0.071083f,0.96923f), new Quaternion(-0.125301f,-0.372823f,-0.194439f,0.898608f)),
            new Pose(29, new Quaternion(0.309611f,-0.526976f,0.436418f,0.660286f), new Quaternion(0.224346f,0.106418f,-0.064543f,0.966529f), new Quaternion(-0.144803f,-0.278758f,-0.179829f,0.932195f)),
            new Pose(30, new Quaternion(0.339421f,-0.606686f,0.375337f,0.613064f), new Quaternion(0.227441f,0.157315f,-0.052605f,0.95956f), new Quaternion(-0.165765f,-0.165945f,-0.158048f,0.959169f)),
            new Pose(31, new Quaternion(-0.353135f,0.67602f,-0.309918f,-0.567665f), new Quaternion(0.229583f,0.200443f,-0.042291f,0.951486f), new Quaternion(-0.182951f,-0.063082f,-0.121451f,0.97355f)),
            new Pose(32, new Quaternion(-0.355139f,0.725701f,-0.25131f,-0.532989f), new Quaternion(0.231577f,0.222903f,-0.037f,0.946212f), new Quaternion(-0.190865f,0.002869f,-0.061632f,0.979675f)),
            new Pose(33, new Quaternion(-0.353301f,0.754084f,-0.212176f,-0.511387f), new Quaternion(0.23061f,0.225246f,-0.036275f,0.945921f), new Quaternion(-0.190638f,0.024015f,0.009277f,0.981323f)),
            new Pose(35, new Quaternion(-0.30995f,0.743819f,-0.132349f,-0.57719f), new Quaternion(0.22902f,0.188185f,-0.045241f,0.953986f), new Quaternion(-0.195898f,-0.051479f,0.098531f,0.974303f)),
            new Pose(36, new Quaternion(-0.280524f,0.696856f,-0.116969f,-0.649628f), new Quaternion(0.227333f,0.155358f,-0.053068f,0.959879f), new Quaternion(-0.205207f,-0.13237f,0.095523f,0.96501f)),
            new Pose(37, new Quaternion(0.251333f,-0.630415f,0.118446f,0.72483f), new Quaternion(0.225334f,0.121627f,-0.061002f,0.964733f), new Quaternion(-0.213177f,-0.222571f,0.075329f,0.948337f)),
            new Pose(38, new Quaternion(0.225664f,-0.562407f,0.125463f,0.785514f), new Quaternion(0.223585f,0.095246f,-0.06713f,0.967694f), new Quaternion(-0.217059f,-0.305468f,0.050273f,0.925769f)),
            new Pose(39, new Quaternion(0.209746f,-0.506253f,0.130833f,0.826194f), new Quaternion(0.222438f,0.079145f,-0.070838f,0.969144f), new Quaternion(-0.217337f,-0.372105f,0.027486f,0.901968f)),
            new Pose(42, new Quaternion(0.205824f,-0.441612f,0.117429f,0.865347f), new Quaternion(0.222306f,0.077338f,-0.071253f,0.969289f), new Quaternion(-0.206395f,-0.478114f,-0.021539f,0.853431f)),
        };
        static readonly Pose[] kickD =
        {
            new Pose(0, new Quaternion(0.081717f,-0.436938f,0.061902f,0.89363f), new Quaternion(0.316104f,-0.016661f,-0.136404f,0.93872f), new Quaternion(-0.140032f,-0.429459f,-0.045236f,0.891016f)),
            new Pose(1, new Quaternion(0.17704f,-0.197293f,0.3488f,0.898928f), new Quaternion(0.300721f,-0.142178f,-0.181143f,0.925494f), new Quaternion(-0.191834f,-0.53586f,-0.055027f,0.820382f)),
            new Pose(2, new Quaternion(0.367413f,0.012217f,0.424905f,0.827233f), new Quaternion(0.222314f,-0.232843f,-0.163603f,0.932521f), new Quaternion(-0.221941f,-0.579865f,-0.020117f,0.783642f)),
            new Pose(3, new Quaternion(0.308396f,0.027525f,0.415467f,0.85529f), new Quaternion(0.23135f,-0.241009f,-0.173788f,0.926385f), new Quaternion(-0.220346f,-0.580051f,-0.022305f,0.783894f)),
            new Pose(4, new Quaternion(0.224795f,0.043758f,0.408903f,0.883374f), new Quaternion(0.258219f,-0.243294f,-0.196257f,0.914119f), new Quaternion(-0.22452f,-0.579553f,-0.016574f,0.783221f)),
            new Pose(5, new Quaternion(0.131294f,0.065375f,0.412731f,0.898967f), new Quaternion(0.299732f,-0.239725f,-0.228611f,0.894667f), new Quaternion(-0.230994f,-0.578718f,-0.007673f,0.782092f)),
            new Pose(6, new Quaternion(0.032031f,0.092443f,0.426332f,0.89926f), new Quaternion(0.345424f,-0.23312f,-0.26346f,0.870015f), new Quaternion(-0.234824f,-0.578188f,-0.002401f,0.781377f)),
            new Pose(7, new Quaternion(-0.051512f,0.118853f,0.44623f,0.885494f), new Quaternion(0.377579f,-0.227775f,-0.287986f,0.850068f), new Quaternion(-0.236435f,-0.577958f,-0.000182f,0.781065f)),
            new Pose(9, new Quaternion(-0.15734f,0.140909f,0.476137f,0.853629f), new Quaternion(0.404794f,-0.222768f,-0.308744f,0.83138f), new Quaternion(-0.234712f,-0.578203f,0.003124f,0.781397f)),
            new Pose(10, new Quaternion(-0.182653f,0.137287f,0.481281f,0.846261f), new Quaternion(0.4103f,-0.221698f,-0.312943f,0.827388f), new Quaternion(-0.236066f,-0.578006f,0.004229f,0.78113f)),
            new Pose(11, new Quaternion(-0.198283f,0.131365f,0.485538f,0.841237f), new Quaternion(0.413581f,-0.221051f,-0.315446f,0.824973f), new Quaternion(-0.235974f,-0.578017f,0.005037f,0.781145f)),
            new Pose(12, new Quaternion(-0.19725f,0.138503f,0.492103f,0.836507f), new Quaternion(0.419869f,-0.219791f,-0.320241f,0.820273f), new Quaternion(-0.237855f,-0.577746f,0.004287f,0.780779f)),
            new Pose(13, new Quaternion(-0.188686f,0.147476f,0.500093f,0.8322f), new Quaternion(0.422389f,-0.219279f,-0.322164f,0.818361f), new Quaternion(-0.239205f,-0.57755f,0.003636f,0.780515f)),
            new Pose(14, new Quaternion(-0.175745f,0.157386f,0.501572f,0.832327f), new Quaternion(0.423286f,-0.219096f,-0.322847f,0.817677f), new Quaternion(-0.239382f,-0.577524f,0.003884f,0.780479f)),
            new Pose(15, new Quaternion(-0.155266f,0.167472f,0.497478f,0.836876f), new Quaternion(0.419284f,-0.21991f,-0.319795f,0.820714f), new Quaternion(-0.238763f,-0.577614f,0.004251f,0.7806f)),
            new Pose(16, new Quaternion(-0.130348f,0.176432f,0.48365f,0.847327f), new Quaternion(0.413747f,-0.221018f,-0.315572f,0.824851f), new Quaternion(-0.237889f,-0.577741f,0.004528f,0.780772f)),
            new Pose(18, new Quaternion(-0.080014f,0.155901f,0.462932f,0.868899f), new Quaternion(0.398102f,-0.224042f,-0.303639f,0.836136f), new Quaternion(-0.232982f,-0.578443f,0.006048f,0.78172f)),
            new Pose(21, new Quaternion(-0.061874f,0.137119f,0.449056f,0.880749f), new Quaternion(0.453399f,-0.208339f,-0.341444f,0.796518f), new Quaternion(-0.164266f,-0.578902f,-0.008632f,0.798633f)),
            new Pose(22, new Quaternion(-0.123157f,0.158729f,0.441163f,0.87465f), new Quaternion(0.493328f,-0.201606f,-0.374593f,0.758724f), new Quaternion(-0.086439f,-0.548064f,-0.036011f,0.831178f)),
            new Pose(23, new Quaternion(-0.208627f,0.189081f,0.427624f,0.858988f), new Quaternion(0.534441f,-0.191633f,-0.407627f,0.715185f), new Quaternion(-0.004017f,-0.462743f,-0.073798f,0.883406f)),
            new Pose(24, new Quaternion(-0.30462f,0.26236f,0.409859f,0.818773f), new Quaternion(0.567503f,-0.175383f,-0.423206f,0.684162f), new Quaternion(0.085084f,-0.334562f,-0.111207f,0.931913f)),
            new Pose(25, new Quaternion(-0.392453f,0.37021f,0.353924f,0.763978f), new Quaternion(0.614496f,-0.108545f,-0.373958f,0.686126f), new Quaternion(0.176463f,-0.178027f,-0.12853f,0.959504f)),
            new Pose(26, new Quaternion(-0.45257f,0.632479f,0.23169f,0.584355f), new Quaternion(0.69144f,0.076514f,-0.198394f,0.690432f), new Quaternion(0.222311f,0.132021f,-0.036892f,0.965291f)),
            new Pose(27, new Quaternion(-0.397893f,0.826714f,0.152035f,0.367572f), new Quaternion(0.710552f,0.160611f,-0.112098f,0.675836f), new Quaternion(0.171177f,0.338759f,0.076592f,0.921995f)),
            new Pose(28, new Quaternion(-0.296915f,0.915446f,0.16521f,0.215652f), new Quaternion(0.700801f,0.183149f,-0.09019f,0.68352f), new Quaternion(0.121811f,0.434404f,0.125709f,0.883546f)),
            new Pose(29, new Quaternion(-0.195768f,0.954879f,0.203551f,0.091916f), new Quaternion(0.676021f,0.189385f,-0.087001f,0.706795f), new Quaternion(0.057638f,0.493079f,0.15211f,0.854642f)),
            new Pose(30, new Quaternion(-0.140013f,0.956762f,0.254617f,-0.013165f), new Quaternion(0.627123f,0.200514f,-0.080708f,0.748329f), new Quaternion(-0.000299f,0.524342f,0.180269f,0.832207f)),
            new Pose(31, new Quaternion(-0.117848f,0.942497f,0.300097f,-0.088046f), new Quaternion(0.560916f,0.213453f,-0.072187f,0.796618f), new Quaternion(-0.047533f,0.525913f,0.199184f,0.825519f)),
            new Pose(32, new Quaternion(-0.125352f,0.927011f,0.330817f,-0.124489f), new Quaternion(0.48732f,0.225423f,-0.062716f,0.841291f), new Quaternion(-0.08043f,0.524387f,0.202525f,0.823123f)),
            new Pose(33, new Quaternion(-0.143352f,0.91854f,0.345413f,-0.128155f), new Quaternion(0.418979f,0.234592f,-0.053921f,0.875509f), new Quaternion(-0.100325f,0.524519f,0.192206f,0.82333f)),
            new Pose(36, new Quaternion(-0.185052f,0.91522f,0.349257f,-0.078403f), new Quaternion(0.285975f,0.247827f,-0.036804f,0.924903f), new Quaternion(-0.119748f,0.52585f,0.166814f,0.825419f)),
            new Pose(39, new Quaternion(-0.204501f,0.9172f,0.341078f,-0.024295f), new Quaternion(0.23396f,0.250498f,-0.030367f,0.938931f), new Quaternion(-0.129457f,0.526505f,0.151715f,0.826448f)),
            new Pose(42, new Quaternion(-0.207267f,0.914249f,0.347585f,0.019343f), new Quaternion(0.23119f,0.240719f,-0.032493f,0.942099f), new Quaternion(-0.13277f,0.526689f,0.146557f,0.826736f)),
            new Pose(45, new Quaternion(-0.21131f,0.911904f,0.349752f,0.038126f), new Quaternion(0.230379f,0.219333f,-0.037715f,0.94731f), new Quaternion(-0.131445f,0.519214f,0.149749f,0.831092f)),
        };
        static readonly Pose[] kickB =
        {
            new Pose(0, new Quaternion(-0.40827f,0.813817f,0.379623f,0.164023f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.152098f,0.528597f,0.094853f,0.829731f)),
            new Pose(1, new Quaternion(-0.43442f,0.640107f,0.631564f,0.051661f), new Quaternion(0.232033f,0.251637f,-0.029862f,0.939121f), new Quaternion(-0.103154f,0.524327f,0.192517f,0.823029f)),
            new Pose(2, new Quaternion(-0.380103f,0.385565f,0.830984f,-0.127775f), new Quaternion(0.271451f,0.236333f,-0.038668f,0.932183f), new Quaternion(-0.085338f,0.511958f,0.223087f,0.825135f)),
            new Pose(3, new Quaternion(-0.338388f,0.411002f,0.840675f,-0.099173f), new Quaternion(0.233244f,0.25156f,-0.030017f,0.938836f), new Quaternion(-0.108094f,0.524834f,0.184875f,0.823824f)),
            new Pose(4, new Quaternion(-0.344476f,0.612848f,0.704455f,-0.097455f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.144982f,0.527191f,0.127497f,0.827523f)),
            new Pose(5, new Quaternion(-0.319583f,0.789637f,0.512803f,-0.106644f), new Quaternion(0.231263f,0.243333f,-0.031849f,0.941431f), new Quaternion(-0.180633f,0.527063f,0.071507f,0.827323f)),
            new Pose(6, new Quaternion(-0.263814f,0.906885f,0.30322f,-0.126568f), new Quaternion(0.230937f,0.234036f,-0.034128f,0.943785f), new Quaternion(-0.203846f,0.525267f,0.033771f,0.82547f)),
            new Pose(7, new Quaternion(-0.188387f,0.964389f,0.104263f,-0.153604f), new Quaternion(0.230874f,0.23231f,-0.03455f,0.944211f), new Quaternion(-0.215296f,0.524624f,0.016555f,0.823494f)),
            new Pose(9, new Quaternion(-0.181078f,0.967015f,0.075419f,-0.162497f), new Quaternion(0.231251f,0.242981f,-0.031935f,0.941522f), new Quaternion(-0.221959f,0.523888f,0.005934f,0.822339f)),
            new Pose(10, new Quaternion(-0.187997f,0.96624f,0.079441f,-0.157249f), new Quaternion(0.231455f,0.24914f,-0.03042f,0.939911f), new Quaternion(-0.222725f,0.523797f,0.00471f,0.822197f)),
            new Pose(11, new Quaternion(-0.19226f,0.965807f,0.082076f,-0.153351f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.222949f,0.523771f,0.004353f,0.822155f)),
            new Pose(12, new Quaternion(-0.199545f,0.964502f,0.080227f,-0.153236f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.223611f,0.523691f,0.003295f,0.822031f)),
            new Pose(13, new Quaternion(-0.196941f,0.964219f,0.081631f,-0.157583f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.223242f,0.523736f,0.003885f,0.8221f)),
            new Pose(14, new Quaternion(-0.195889f,0.962765f,0.076273f,-0.169978f), new Quaternion(0.231316f,0.244916f,-0.03146f,0.94102f), new Quaternion(-0.223325f,0.523726f,0.003753f,0.822085f)),
            new Pose(15, new Quaternion(-0.194225f,0.960209f,0.065315f,-0.189762f), new Quaternion(0.230826f,0.230986f,-0.034874f,0.944536f), new Quaternion(-0.223276f,0.521943f,0.003358f,0.823233f)),
            new Pose(18, new Quaternion(-0.181181f,0.943587f,0.018595f,-0.276534f), new Quaternion(0.228799f,0.183577f,-0.046346f,0.954884f), new Quaternion(-0.218647f,0.48296f,0.000902f,0.847905f)),
            new Pose(21, new Quaternion(-0.163838f,0.928285f,-0.006536f,-0.33377f), new Quaternion(0.227477f,0.157964f,-0.052451f,0.959453f), new Quaternion(-0.197828f,0.438645f,0.030813f,0.876074f)),
            new Pose(24, new Quaternion(-0.16924f,0.935814f,-0.024708f,-0.30822f), new Quaternion(0.227418f,0.15689f,-0.052705f,0.959629f), new Quaternion(-0.173272f,0.440987f,0.080146f,0.876974f)),
            new Pose(27, new Quaternion(-0.238921f,0.955367f,-0.010656f,-0.173426f), new Quaternion(0.229662f,0.202235f,-0.041858f,0.951107f), new Quaternion(-0.143199f,0.502011f,0.13234f,0.842595f)),
            new Pose(30, new Quaternion(-0.285456f,0.954249f,0.056571f,-0.068729f), new Quaternion(0.231475f,0.249766f,-0.030266f,0.939745f), new Quaternion(-0.113482f,0.525335f,0.17653f,0.82461f)),
            new Pose(33, new Quaternion(-0.28706f,0.94616f,0.147303f,-0.026079f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.101791f,0.52418f,0.194625f,0.822797f)),
            new Pose(36, new Quaternion(-0.265843f,0.931371f,0.248396f,0.013226f), new Quaternion(0.231536f,0.251668f,-0.029798f,0.939237f), new Quaternion(-0.101724f,0.524172f,0.194727f,0.822786f)),
            new Pose(39, new Quaternion(-0.233974f,0.918937f,0.313601f,0.049655f), new Quaternion(0.231377f,0.246749f,-0.031009f,0.940541f), new Quaternion(-0.107474f,0.524773f,0.185835f,0.823728f)),
            new Pose(41, new Quaternion(-0.217126f,0.915835f,0.331623f,0.064255f), new Quaternion(0.230771f,0.229498f,-0.035237f,0.944899f), new Quaternion(-0.114432f,0.525418f,0.175056f,0.82474f)),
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

        // A straight interpolation across the low pivot picks opposite
        // winding directions for the humerus and wrist. Pass through the
        // entry grip first, then follow the authored turn down to the floor.
        internal static Pose PivotGrip(MoveId move, Pose from, int age, int joinAge)
        {
            if (move == MoveId.KickBack)
            {
                Pose high = Sample(move, 5, 0f, 0f, 0f);
                if (age <= 4) return from.Blend(high, Mathf.SmoothStep(0f, 1f, (age + 1f) / 5f));
                Pose exit = Sample(move, joinAge, 0f, 0f, 0f);
                return high.Blend(exit, (age - 4f) / (joinAge - 4f));
            }
            if (age <= 2) return from.Blend(kickD[0], (age + 1f) / 3f);
            // Slow the flip to half speed, then catch up over the settled
            // part of the track. The original pose is reached at age 12.
            float clock = age <= 6 ? .5f * (age - 2) : age <= 8 ? age - 4 : 2 * age - joinAge;
            int tick = Mathf.FloorToInt(clock);
            Pose a = Sample(move, tick, 0f, 0f, 0f);
            return clock == tick ? a : a.Blend(Sample(move, tick + 1, 0f, 0f, 0f), clock - tick);
        }

        internal static Pose Sample(MoveId move, int age, float brace, float rest, float elbowFollow)
        {
            if (move == MoveId.None) return Stance(brace, rest, elbowFollow);
            Pose[] arc = move switch
            {
                MoveId.Jab => jab,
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
