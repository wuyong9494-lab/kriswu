using UnityEngine;

namespace BladeRift.SF4
{
    public sealed class SF4RenderInterpolator : MonoBehaviour
    {
        private Vector3 prevSimPos;
        private Vector3 currSimPos;
        private float prevVelX;
        public float PivotBlend { get; private set; }
        public float StopBrakeBlend { get; private set; }

        private void Awake()
        {
            prevSimPos = transform.position;
            currSimPos = transform.position;
        }

        public void PushSimulationSample(Vector3 newPos, float velX, bool snapImmediate)
        {
            if (snapImmediate)
            {
                prevSimPos = currSimPos = newPos;
                prevVelX = 0f;
                PivotBlend = StopBrakeBlend = 0f;
                transform.position = newPos;
                return;
            }
            prevSimPos = currSimPos;
            currSimPos = newPos;
            if (Mathf.Abs(prevVelX) > 1.8f && Mathf.Abs(velX) > 1.2f && Mathf.Sign(prevVelX) != Mathf.Sign(velX))
                PivotBlend = 1f;
            else if (Mathf.Abs(prevVelX) > 2.0f && Mathf.Abs(velX) < 0.25f)
                StopBrakeBlend = 1f;
            prevVelX = velX;
        }

        public void ApplyInterpolatedVisual(float alpha, float dt)
        {
            transform.position = Vector3.LerpUnclamped(prevSimPos, currSimPos, Mathf.Clamp01(alpha));
            if (PivotBlend > 0f) PivotBlend = Mathf.MoveTowards(PivotBlend, 0f, 12f * dt);
            if (StopBrakeBlend > 0f) StopBrakeBlend = Mathf.MoveTowards(StopBrakeBlend, 0f, 10f * dt);
        }
    }
}
